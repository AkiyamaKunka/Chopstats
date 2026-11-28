import AppIntents
import Flutter
import Foundation
import UIKit
import os

/// "Check new photos" (检查新照片), an action Shortcuts, Siri, Spotlight
/// and the Action button can run with no set-up, and that a Shortcuts
/// automation can run when the Camera closes (2026-11-28). iOS has no
/// public way to wake an app when a photo is taken; this is the trigger
/// the user can attach to taking one.
///
/// Run while Chopstats is not on screen, it starts the app's Dart code with
/// no UI (HeadlessScanRunner.swift, lib/ui/intent_scan.dart) and runs the
/// background photo scan iOS's own refresh runs: the same guards (Watch
/// Camera Roll, an AI service set up, an https:// own-server address, a
/// pause, the consent to send to that service, photo access), the same
/// consent check before each send, the same limits (photos started within
/// 15 s, the run over by 22 s, counted from the top of perform()). It adds
/// no background mode, no entitlement and no target. It answers with the
/// number of new meals it logged and one line for Shortcuts and Siri, built
/// in the app's own language: by Dart when Dart ran, else from
/// Localizable.strings (the same text as app_en.arb and app_zh.arb, which a
/// test keeps equal).
///
/// Available from iOS 16 (App Intents); the app still runs on iOS 15, where
/// the action does not exist (AppIntents is weak-linked).
@available(iOS 16.0, *)
struct CheckNewPhotosIntent: AppIntent {
  static let title: LocalizedStringResource = "Check new photos"

  static let description: IntentDescription? = IntentDescription(
    "Checks new photos for meals and logs them, as Chopstats does when it opens. Needs Watch Camera Roll on in Chopstats."
  )

  /// "Allows the app intent to run at any time, including when the device
  /// is locked" (IntentAuthenticationPolicy.alwaysAllowed; the default asks
  /// for an unlock first). The scan already runs on a locked phone when iOS
  /// starts it: the app's keys are readable from the first unlock after a
  /// restart on. Before that first unlock the action says so and reads
  /// nothing (CheckNewPhotos.dataState).
  static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

  // openAppWhenRun stays at its default (false), and supportedModes (iOS
  // 26) at its default too: the action never brings the app forward. The
  // built metadata says so (CI's iOS build checks it).

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
    let answer = await CheckNewPhotos.check(.live)
    return .result(value: answer.meals, dialog: IntentDialog("\(answer.line)"))
  }
}

/// The action's App Shortcut: in Shortcuts (under Chopstats), Spotlight,
/// Siri and the Action button from install, with no set-up. Every phrase
/// names the app (${applicationName}: Chopstats, 筷拍 in Chinese, from
/// CFBundleDisplayName and zh-Hans.lproj/InfoPlist.strings);
/// AppShortcuts.strings has them in both languages (the string catalog form
/// needs an iOS 17 deployment target). shortTitle and systemImageName are
/// the tile's (iOS 17 on; photo.badge.checkmark is in SF Symbols from iOS
/// 17 too).
@available(iOS 16.0, *)
struct ChopstatsShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: CheckNewPhotosIntent(),
      phrases: [
        "Check new photos in \(.applicationName)",
        "Log my meal photos with \(.applicationName)",
      ],
      shortTitle: "Check new photos",
      systemImageName: "photo.badge.checkmark")
  }
}

/// The action's steps that need no AppIntents type (RunnerTests drive
/// them).
enum CheckNewPhotos {
  /// What the action answers.
  struct Answer: Equatable {
    var meals: Int
    var line: String
    /// For the system log.
    var outcome: String
  }

  /// Whether the app's data can be read now.
  enum DataState: Equatable {
    case readable
    /// Before the first unlock after a restart: app files are protected
    /// until then (the default FileProtectionType
    /// .completeUntilFirstUserAuthentication), and UserDefaults reads as
    /// empty.
    case lockedSinceRestart
    /// There is no preferences file: never opened, or opened so recently
    /// that the system has not written the file out yet. [check] asks
    /// appWasOpened either way.
    case neverWritten
  }

  /// The lines iOS's side says itself (the keys are app_en.arb's).
  enum NativeLine: String, CaseIterable {
    case appOpen = "checkPhotosAppOpen"
    case locked = "checkPhotosLocked"
    case openOnce = "checkPhotosOpenOnce"
    case notStarted = "checkPhotosNotStarted"
    case busy = "checkPhotosBusy"
    case outOfTime = "checkPhotosOutOfTime"
    case error = "checkPhotosError"
  }

  /// What [check] needs from the app and the system (RunnerTests fake it).
  struct Environment {
    var appState: @MainActor () -> UIApplication.State
    var dataState: () -> DataState
    /// Whether the app has written any of its preferences ('flutter.' keys).
    var appWasOpened: () -> Bool
    var now: () -> Date
    var run: @MainActor (_ started: Date, _ stamp: String) async -> HeadlessScanRunner.Result
    var line: (NativeLine) -> String

    @MainActor
    static var live: Environment {
      Environment(
        appState: { UIApplication.shared.applicationState },
        dataState: { CheckNewPhotos.dataState(preferences: CheckNewPhotos.preferencesFile()) },
        appWasOpened: { CheckNewPhotos.appWasOpened(.standard) },
        now: { Date() },
        run: { started, stamp in
          await HeadlessScanRunner.shared.request(started: started, stamp: stamp)
        },
        line: { CheckNewPhotos.nativeLine($0, language: CheckNewPhotos.appLanguage(.standard)) })
    }
  }

  private static let log = Logger(
    subsystem: "dev.calorietracker.calorieTracker", category: "CheckNewPhotos")

  /// The action, from the top of perform(). Never throws; nothing is
  /// written before the app is known to have been opened and its data
  /// readable (a preference written by a run before the first open would
  /// make the app miss its first launch: AppSettings.load firstLaunch).
  @MainActor
  static func check(_ env: Environment) async -> Answer {
    // Dart's budgets count from here (backgroundRunStart).
    let started = env.now()
    let state = env.appState()
    log.notice("check: start, app \(stateName(state), privacy: .public)")
    let answer: Answer
    if state != .background {
      // .active, or .inactive (moving to or from the screen, Control
      // Center over it): the open app checks photos itself.
      answer = Answer(meals: 0, line: env.line(.appOpen), outcome: "app_open")
    } else {
      switch env.dataState() {
      case .lockedSinceRestart:
        answer = Answer(meals: 0, line: env.line(.locked), outcome: "locked_since_restart")
      case .readable, .neverWritten:
        // No file is no proof the app was never opened (review,
        // 2026-11-28): the system writes the preferences file out some
        // time after the app set them, and until then they are only in
        // memory, where appWasOpened finds them. Right after the first
        // open, the action said to open Chopstats once.
        if !env.appWasOpened() {
          answer = Answer(meals: 0, line: env.line(.openOnce), outcome: "never_opened")
        } else {
          answer = answerFor(await env.run(started, launchStamp(started)), env: env)
        }
      }
    }
    let waited = env.now().timeIntervalSince(started)
    log.notice(
      "check: end, \(answer.outcome, privacy: .public), meals \(answer.meals, privacy: .public), \(waited, format: .fixed(precision: 1), privacy: .public) s"
    )
    return answer
  }

  /// What the action says for a run's [result].
  static func answerFor(_ result: HeadlessScanRunner.Result, env: Environment) -> Answer {
    switch result {
    case .answered(let a):
      let outcome =
        a.overlapped ? "overlapped" : "run \(a.stop ?? "unknown"), waiting \(a.waiting)"
      return Answer(meals: a.meals, line: a.line, outcome: outcome)
    case .busy:
      return Answer(meals: 0, line: env.line(.busy), outcome: "busy")
    case .appOnScreen:
      return Answer(meals: 0, line: env.line(.appOpen), outcome: "app_open_after_wait")
    case .notStarted:
      return Answer(meals: 0, line: env.line(.notStarted), outcome: "not_started")
    case .timedOut:
      return Answer(meals: 0, line: env.line(.outOfTime), outcome: "timed_out")
    case .cancelled:
      return Answer(meals: 0, line: env.line(.outOfTime), outcome: "cancelled")
    case .failed:
      return Answer(meals: 0, line: env.line(.error), outcome: "bad_answer")
    }
  }

  /// UTC, milliseconds: AppDelegate.stampBackgroundLaunch's format, which
  /// Dart's DateTime.parse reads.
  static func launchStamp(_ date: Date) -> String {
    let format = ISO8601DateFormatter()
    format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return format.string(from: date)
  }

  /// The app's preferences file, which iOS protects until the first unlock
  /// after a restart.
  static func preferencesFile() -> URL? {
    guard let id = Bundle.main.bundleIdentifier,
      let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
    else { return nil }
    return library.appendingPathComponent("Preferences/\(id).plist")
  }

  /// [DataState] from a read of [preferences]. NOT
  /// UIApplication.isProtectedDataAvailable: that is false whenever the
  /// phone is locked ("false if data protection is enabled and the device
  /// is currently locked"), and a locked phone, the Lock Screen camera, is
  /// where this action is wanted most. The preferences file is protected
  /// only until the first unlock after a restart, like the rest of the
  /// app's data. Anything unexpected reads as readable: the guards after
  /// this decide then.
  static func dataState(preferences: URL?) -> DataState {
    guard let url = preferences else { return .readable }
    do {
      _ = try Data(contentsOf: url, options: [.uncached])
      return .readable
    } catch let error as NSError {
      if error.domain == NSCocoaErrorDomain,
        error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError
      {
        return .neverWritten
      }
      if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoPermissionError {
        return .lockedSinceRestart
      }
      if let posix = error.userInfo[NSUnderlyingErrorKey] as? NSError,
        posix.domain == NSPOSIXErrorDomain,
        posix.code == Int(EPERM) || posix.code == Int(EACCES)
      {
        return .lockedSinceRestart
      }
      return .readable
    }
  }

  /// Whether the app has written any of its own preferences: Dart's
  /// shared_preferences keys all start with "flutter.".
  static func appWasOpened(_ defaults: UserDefaults) -> Bool {
    defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("flutter.") }
  }

  /// shared_preferences' name for Dart's 'settings.app_language'
  /// (AppSettings._kAppLanguage): 'system', 'en' or 'zh'.
  static let appLanguageDefaultsKey = "flutter.settings.app_language"

  static func appLanguage(_ defaults: UserDefaults) -> String {
    defaults.string(forKey: appLanguageDefaultsKey) ?? "system"
  }

  /// [line] in [language] ('en', 'zh', else the phone's, as Dart's
  /// localizationsFor picks: Chinese when the phone's first language is,
  /// else English), from [bundle]'s Localizable.strings; English when that
  /// language has no such line; the key itself when neither has.
  static func nativeLine(
    _ line: NativeLine, language: String, bundle: Bundle = .main,
    preferred: [String] = Locale.preferredLanguages
  ) -> String {
    let code: String
    switch language {
    case "zh": code = "zh-Hans"
    case "en": code = "en"
    default: code = (preferred.first ?? "en").hasPrefix("zh") ? "zh-Hans" : "en"
    }
    for lproj in [code, "en"] {
      if let path = bundle.path(forResource: lproj, ofType: "lproj"),
        let table = Bundle(path: path)
      {
        let text = table.localizedString(forKey: line.rawValue, value: nil, table: nil)
        if text != line.rawValue { return text }
      }
    }
    return line.rawValue
  }

  static func stateName(_ state: UIApplication.State) -> String {
    switch state {
    case .active: return "active"
    case .inactive: return "inactive"
    case .background: return "background"
    @unknown default: return "unknown"
    }
  }
}

/// Whether this phone has the action, for Settings (2026-11-28): the
/// "Shortcuts automation" row and its set-up page show only where Shortcuts
/// can run Check new photos, and the page's steps follow the iOS version
/// (iOS 27 builds automations into shortcuts; iOS 26 has its own Automation
/// list).
///
/// Channel `dev.calorietracker/checkphotos` (Dart side:
/// lib/services/photo/shortcuts_runs.dart):
///   status → {available: Bool, iosMajor: Int}
///     available: iOS 16 or later, where the action exists (App Intents;
///     the app still runs on iOS 15, AppIntents weak-linked), and not an
///     iPhone app running on a Mac, which has no Camera to automate.
///     iosMajor: the system's major version.
///
/// Registered for every engine (AppDelegate.registerAppPlugins); only the
/// app's own engine calls it. It reads nothing of the user's and writes
/// nothing, and it answers in a simulator too.
final class CheckNewPhotosPlugin: NSObject, FlutterPlugin {
  static let channelName = "dev.calorietracker/checkphotos"

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: channelName, binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(CheckNewPhotosPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "status":
      result(CheckNewPhotos.status())
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

extension CheckNewPhotos {
  /// What CheckNewPhotosPlugin answers to `status`.
  static func status(
    onMac: Bool = ProcessInfo.processInfo.isiOSAppOnMac,
    iosMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
  ) -> [String: Any] {
    ["available": actionAvailable(onMac: onMac), "iosMajor": iosMajor]
  }

  /// CheckNewPhotosIntent and its App Shortcut are iOS 16 and later; an
  /// iPhone app on a Mac has them in no Shortcuts automation worth setting
  /// up (no Camera app), so Settings offers none there.
  static func actionAvailable(onMac: Bool) -> Bool {
    if onMac { return false }
    if #available(iOS 16.0, *) { return true }
    return false
  }
}
