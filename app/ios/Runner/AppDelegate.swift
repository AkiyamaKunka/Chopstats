import Flutter
import UIKit
import UserNotifications
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// MUST equal photoBackfillUniqueName (lib/services/photo/background.dart)
  /// and the Info.plist BGTaskSchedulerPermittedIdentifiers entry: iOS only
  /// launches identifiers registered before didFinishLaunching returns.
  static let photoBackfillIdentifier = "calorietracker.photo.backfill.periodic"

  /// SPIKE BUILD: the notification center's delegate, which hands
  /// everything but the mealtime reminder's button on to this app delegate
  /// (MealtimeSpike.swift). Held here: the center holds its delegate
  /// weakly.
  static let notificationProxy = NotificationCenterProxy()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // The backup-excluded local store (lib/services/local_store.dart):
    // made and flagged at every launch, before either engine can write.
    AppDelegate.prepareLocalStore()
    // A tap on one of the app's cards, and a card that comes while the app
    // is open, reach flutter_local_notifications only through this: the
    // FlutterAppDelegate hands them to the plugins registered with it
    // (FlutterPlugin.h), and nothing else makes it the notification
    // center's delegate. Without it (up to 1.8.0) a tap only opened the
    // app, so a Logged meals card could not open its meal, and a card that
    // came while the app was open was dropped: not shown, not kept in
    // Notification Center (simulator, 2026-11-28). Set before launching
    // finishes, or the tap that launched the app can reach no one.
    // SPIKE BUILD (2026-11-29): through the proxy, which keeps the
    // mealtime reminder's Check photos button for itself and hands every
    // other response, and every card that comes while the app is open, to
    // this app delegate as before (MealtimeSpike.swift). The button's
    // category is registered here too, before launching finishes: a tap
    // that launched the app needs it.
    AppDelegate.notificationProxy.next = self
    UNUserNotificationCenter.current().delegate = AppDelegate.notificationProxy
    MealtimeSpike.registerCategory(language: CheckNewPhotos.appLanguage(.standard))
    // The background run gets its own Flutter engine; it needs the same
    // plugins (photo library, database, notifications, HTTP) registered.
    // workmanager calls this right after it creates and starts that engine,
    // before Dart's task runs: the earliest moment the run's clock can
    // start from here.
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      let stamp = AppDelegate.stampBackgroundLaunch()
      // SPIKE BUILD: whether protected data is off (the phone locked) as
      // this refresh run starts, beside its stamp (background_glue.dart
      // lockedFromNativeStamp).
      MainActor.assumeIsolated {
        MealtimeSpike.stampRefreshLock(
          stamp: stamp, locked: !UIApplication.shared.isProtectedDataAvailable)
      }
      // A refresh engine exists from now on: the Check new photos action
      // waits for its run, or says one is going (HeadlessScanRunner.swift).
      // On the main thread, where workmanager creates its engines.
      MainActor.assumeIsolated { HeadlessScanRunner.noteRefreshEngine() }
      AppDelegate.registerEnginePlugins(with: registry)
    }
    // BGAppRefreshTask: the OS grants ~30 s a few times a day at moments
    // it picks from usage; the plugin re-submits the next request with
    // this earliest-begin gap each time the task runs.
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: AppDelegate.photoBackfillIdentifier,
      frequency: NSNumber(value: 30 * 60))
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // SPIKE BUILD: the spike log says whether the UI's engine had started
    // in the process a reminder's tap came to.
    MealtimeSpike.appEngineStarted = true
    AppDelegate.registerEnginePlugins(with: engineBridge.pluginRegistry)
  }

  /// Every plugin an engine of this app gets: the generated registrant's,
  /// then the app's own. The app's engine, workmanager's background
  /// engine and the Check new photos action's (HeadlessScanRunner.swift)
  /// all register exactly these. App-local plugins are not in the generated
  /// registrant. A headless engine needs ImageIOPlugin most: its GPU is off
  /// for the whole run, so HEIC can only be decoded through ImageIO there
  /// (2026-10-18).
  static func registerEnginePlugins(with registry: FlutterPluginRegistry) {
    GeneratedPluginRegistrant.register(with: registry)
    registerAppPlugins(with: registry)
  }

  /// shared_preferences' name for Dart's 'background.native_launch_iso'
  /// (lib/ui/background_glue.dart backgroundNativeLaunchPrefsKey).
  static let backgroundLaunchDefaultsKey = "flutter.background.native_launch_iso"

  /// Records when workmanager started a background run's engine
  /// (2026-10-19), right after creating it (workmanager_apple
  /// BackgroundWorker.performBackgroundRequest: FlutterEngine(...), run,
  /// then this callback). iOS's ~30 s grant is already running then —
  /// the process launch and the shell's creation came out of it uncounted
  /// — and the rest of the boot before Dart's task does too; the run counts
  /// its time budgets from this stamp (backgroundRunStart) instead of
  /// from its entry into Dart. The stamp still lands before that run's
  /// Dart reads it: executeTask is sent after this callback. UTC ISO 8601
  /// with milliseconds, which Dart's DateTime.parse reads.
  @discardableResult
  static func stampBackgroundLaunch(
    _ defaults: UserDefaults = .standard, now: Date = Date()
  ) -> String {
    let format = ISO8601DateFormatter()
    format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let stamp = format.string(from: now)
    defaults.set(stamp, forKey: backgroundLaunchDefaultsKey)
    return stamp
  }

  /// MUST equal localStoreDirName (lib/services/local_store.dart).
  static let localStoreDirectoryName = "bitewise_local"

  /// Creates Application Support/bitewise_local and excludes it from iCloud
  /// and computer backups (design F1, 2026-10-23). The flag on the
  /// directory covers every document Dart writes inside it, so state that
  /// hints at location or is only valid on this device (the photo library's
  /// change token) is never restored onto another phone. Dart never creates
  /// the directory on iOS — one it made would be backed up until a launch
  /// flagged it — so this runs first thing at every launch: idempotent, and
  /// it re-applies the flag whatever a restore or an earlier failed launch
  /// left. Never throws; nil when the directory could not be prepared, and
  /// Dart's store then reads {} and refuses writes.
  @discardableResult
  static func prepareLocalStore(
    in support: URL? = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask
    ).first
  ) -> URL? {
    guard let support = support else { return nil }
    var directory = support.appendingPathComponent(
      localStoreDirectoryName, isDirectory: true)
    do {
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try directory.setResourceValues(values)
      return directory
    } catch {
      return nil
    }
  }

  /// The plugins that live in this target (ImageIOPlugin.swift,
  /// BackgroundTimePlugin.swift, PhotoChangesPlugin.swift,
  /// PlacesPlugin.swift, CloudBackupPlugin.swift,
  /// BackgroundSchedulePlugin.swift, and CheckNewPhotosPlugin in
  /// CheckNewPhotosIntent.swift), for every engine: the app's own and
  /// workmanager's headless background engine. Only the app's engine calls
  /// the background-time, places, background-schedule and check-photos
  /// channels; registering them in both keeps one path. The photo change
  /// history is read by both, and so is iCloud Backup (the background run
  /// may update a backup this install already owns).
  static func registerAppPlugins(with registry: FlutterPluginRegistry) {
    if let registrar = registry.registrar(forPlugin: "ImageIOPlugin") {
      ImageIOPlugin.register(with: registrar)
    }
    if let registrar = registry.registrar(forPlugin: "BackgroundTimePlugin") {
      BackgroundTimePlugin.register(with: registrar)
    }
    if let registrar = registry.registrar(forPlugin: "PhotoChangesPlugin") {
      PhotoChangesPlugin.register(with: registrar)
    }
    if let registrar = registry.registrar(forPlugin: "PlacesPlugin") {
      PlacesPlugin.register(with: registrar)
    }
    if let registrar = registry.registrar(forPlugin: "CloudBackupPlugin") {
      CloudBackupPlugin.register(with: registrar)
    }
    if let registrar = registry.registrar(forPlugin: "BackgroundSchedulePlugin") {
      BackgroundSchedulePlugin.register(with: registrar)
    }
    if let registrar = registry.registrar(forPlugin: "CheckNewPhotosPlugin") {
      CheckNewPhotosPlugin.register(with: registrar)
    }
    // SPIKE BUILD: the mealtime reminder's category (MealtimeSpike.swift).
    if let registrar = registry.registrar(forPlugin: "MealtimeSpikePlugin") {
      MealtimeSpikePlugin.register(with: registrar)
    }
  }
}
