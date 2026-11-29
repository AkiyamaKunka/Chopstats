import Flutter
import Foundation
import UIKit
import os

/// The Check new photos action's engine (2026-11-28): a Flutter engine with
/// no UI, started at the Dart entry point that runs the background photo
/// scan once and answers (lib/ui/intent_scan.dart checkNewPhotosMain), one
/// at a time in the process, and always destroyed before the action
/// returns.
///
/// HOW IT RUNS (workmanager_apple 0.9.1+2 BackgroundWorker.swift does the
/// same for iOS's own refresh): FlutterEngine(name:project:nil,
/// allowHeadlessExecution: true) on the main thread; run at a named entry
/// point; then every plugin the app's engines get (GeneratedPluginRegistrant
/// and AppDelegate.registerAppPlugins, as workmanager's registrant callback
/// registers them), then this file's channel, all before the main thread
/// is let go, so Dart's first call finds them. Dart's `done` is the answer;
/// the engine is destroyed after it (destroyContext, as workmanager's
/// cleanupFlutterResources), or at [backstop] after the top of perform(),
/// or when iOS cancels the action. Never from inside one of its own channel
/// handlers: the destroy is queued behind the reply.
///
/// WHAT GOES WRONG IF THE ENGINE OUTLIVES ITS TIME: workmanager's refresh
/// handler only cancels an Operation when iOS's grant expires
/// (WorkmanagerPlugin.handlePeriodicTask's expirationHandler); its engine
/// goes on until Dart replies, and iOS suspends or kills the process with
/// a photo mid-analysis, its ledger row left 'processing' (20 to 30 minutes
/// before a later run may take it), and the task never completed. Dart's
/// own deadline (iosRunDeadline, 22 s from the top of perform()) releases
/// the photo in flight first; [backstop] (25 s) is for a Dart that never
/// answers. An intent gets about 30 s (Apple: App Intents run in the
/// background for up to 30 seconds), so the engine is gone with about 5 s
/// to spare.
///
/// THE FOUR CASES THIS HAS TO SURVIVE:
///  1. Chopstats was not running. iOS launches the process in the
///     background to perform the action: AppDelegate's didFinishLaunching
///     runs (it registers workmanager's task and its registrant callback)
///     but no scene connects, and in this app's UIScene life cycle only a
///     connected scene's storyboard creates the FlutterViewController that
///     creates the app's own engine (Flutter 3.44.2
///     FlutterViewController.mm sharedSetupWithProject; FlutterAppDelegate
///     makes a launch engine only for an app that registers plugins on the
///     app delegate itself, which this one does not: it implements
///     FlutterImplicitEngineDelegate). So this engine is the only one, and
///     main() never runs. The user's next open connects a scene and starts
///     the app as usual.
///  2. Chopstats is suspended with its own engine alive. iOS resumes the
///     process in the background (the state stays .background, so the
///     action runs). Two engines then share the process, as with every
///     refresh run since 2026-09-30: one preferences store, one database
///     file (each engine its own connection), and the photo ledger's
///     reservations decide which engine checks a photo. A meal saved here
///     reaches the open app through the note background_glue.dart leaves
///     for it (refresh_signal.dart). If the user brings Chopstats to the
///     screen meanwhile, Dart hears `appOnScreen` and starts no further
///     photo: the open app checks photos itself.
///  3. iOS's own refresh (workmanager) is running, or starts during this
///     run. Before this engine starts: a refresh engine created less than
///     [refreshEngineMaxAge] ago whose run has not finished, and has not
///     said it skipped, counts as a run going ([refreshGoing]), so the
///     request waits, as a follow-up, or answers [Result.busy]. During
///     this run: workmanager creates its engine anyway (nothing here can
///     stop it), but its Dart finds `flutter.background.intent_run_iso`,
///     which this file writes before this engine starts and removes once
///     it is gone, does nothing, and writes only that it skipped
///     (background_glue.dart otherBackgroundRunGoing, refreshSkippedPrefsKey).
///     The action's own Dart asks nothing of the kind: this runner is
///     what keeps its runs one at a time.
///  4. iOS cancels perform() (its time, or the user stops the shortcut).
///     The task's cancellation ends the run at once: the engine is
///     destroyed on the main thread and the action answers. Dart's
///     deadline will usually have released the photo already; if not, its
///     row is left as a killed run's would be.
///
/// A second request while a run goes does not start a second engine: it
/// waits for that run to end and then runs once more (a follow-up), so a
/// photo taken after the first run listed the library still gets a run (the
/// Camera can close twice within seconds). Only one follow-up waits; a third
/// request, or a follow-up that cannot start within [followUpLatestStart]
/// of its own request, answers [Result.busy] at once.
@MainActor
final class HeadlessScanRunner {
  /// MUST equal intentScanChannelName (lib/ui/intent_scan.dart).
  static let channelName = "dev.calorietracker/intentscan"
  /// MUST equal intentScanEntrypoint and intentScanLibraryUri.
  static let entrypoint = "checkNewPhotosMain"
  static let libraryURI = "package:calorie_tracker/ui/intent_scan.dart"

  /// shared_preferences' name for Dart's 'background.intent_run_iso'
  /// (background_glue.dart intentRunPrefsKey).
  static let intentRunDefaultsKey = "flutter.background.intent_run_iso"

  /// From the top of perform(): the engine is gone by then, whatever Dart
  /// does. Dart's own run is over by 22 s (iosRunDeadline) plus at most
  /// 1.5 s to release the photo in flight (iosAbandonLimit).
  static let backstop: TimeInterval = 25

  /// A follow-up starts only this soon after its own request began: its
  /// photos are offered only within 15 s of that (iosBackgroundBudget),
  /// counted from there.
  static let followUpLatestStart: TimeInterval = 12

  /// How long a refresh engine counts as running without a finished entry:
  /// its run is over 22 s after it began, and iOS's grant ends at about
  /// 30 s.
  nonisolated static let refreshEngineMaxAge: TimeInterval = 30

  static let shared = HeadlessScanRunner()

  /// When workmanager last created an engine for iOS's refresh
  /// (AppDelegate's registrant callback, [noteRefreshEngine]).
  static private(set) var refreshEngineStartedAt: Date?

  /// Called on the main thread by AppDelegate's workmanager registrant
  /// callback, right after workmanager created and started a refresh
  /// engine.
  static func noteRefreshEngine(at now: Date = Date()) {
    refreshEngineStartedAt = now
  }

  /// How a request ended.
  enum Result: Equatable {
    /// Dart's answer.
    case answered(Answer)
    /// Another run was going, and no follow-up could run in time.
    case busy
    /// Chopstats came to the screen while the request waited: no engine
    /// was started, the open app checks photos itself.
    case appOnScreen
    /// The engine would not start.
    case notStarted
    /// No answer by [backstop].
    case timedOut
    /// iOS cancelled the action.
    case cancelled
    /// Dart answered with something that is not an answer.
    case failed
  }

  /// Dart's `done` (intent_scan.dart intentScanReply).
  struct Answer: Equatable {
    var meals: Int
    var leftovers: Int
    var waiting: Int
    var stop: String?
    var overlapped: Bool
    var line: String
    /// SPIKE BUILD: a mealtime reminder's run also answers the line its
    /// result card says (intent_scan.dart reminderCardLine).
    var card: String?

    init(
      meals: Int = 0, leftovers: Int = 0, waiting: Int = 0, stop: String? = nil,
      overlapped: Bool = false, line: String, card: String? = nil
    ) {
      self.meals = meals
      self.leftovers = leftovers
      self.waiting = waiting
      self.stop = stop
      self.overlapped = overlapped
      self.line = line
      self.card = card
    }

    /// Nil for anything that is not Dart's map with a line.
    init?(_ arguments: Any?) {
      guard let map = arguments as? [String: Any], let line = map["line"] as? String,
        !line.isEmpty
      else { return nil }
      func count(_ key: String) -> Int { max(0, (map[key] as? NSNumber)?.intValue ?? 0) }
      self.init(
        meals: count("meals"), leftovers: count("leftovers"), waiting: count("waiting"),
        stop: map["stop"] as? String, overlapped: (map["overlapped"] as? Bool) ?? false,
        line: line, card: (map["card"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }
  }

  /// What the runner needs from the process (RunnerTests fake it).
  struct Environment {
    var makeEngine: @MainActor () -> HeadlessScanEngine
    var now: () -> Date
    /// Waits; false when the task was cancelled.
    var sleep: (TimeInterval) async -> Bool
    /// Runs [work] on the main thread after [delay] seconds.
    var after: (_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> Void
    var appOnScreen: @MainActor () -> Bool
    var defaults: UserDefaults
    /// Whether iOS's own refresh is running ([refreshGoing]).
    var refreshGoing: @MainActor () -> Bool
    /// Where UIApplication.didBecomeActiveNotification is heard.
    var notifications: NotificationCenter
    /// SPIKE BUILD: UIApplication.isProtectedDataAvailable, read as each
    /// run starts (a follow-up's after its wait): false about 10 s after a
    /// phone with a passcode locks, never on one without. Not a guard: the
    /// run's entry keeps it (Dart's 'locked=' arg).
    var protectedDataAvailable: @MainActor () -> Bool = { true }

    static var live: Environment {
      Environment(
        makeEngine: { FlutterHeadlessScanEngine() },
        now: { Date() },
        sleep: { seconds in
          do {
            try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            return true
          } catch {
            return false
          }
        },
        after: { delay, work in
          DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay)) {
            MainActor.assumeIsolated { work() }
          }
        },
        appOnScreen: { UIApplication.shared.applicationState != .background },
        defaults: .standard,
        refreshGoing: {
          HeadlessScanRunner.refreshGoing(
            startedAt: HeadlessScanRunner.refreshEngineStartedAt, now: Date(),
            defaults: .standard)
        },
        notifications: .default,
        protectedDataAvailable: { UIApplication.shared.isProtectedDataAvailable })
    }
  }

  private let env: Environment
  private var current: Run?
  private var followUpWaiting = false

  init(_ env: Environment = .live) {
    self.env = env
  }

  /// Whether a run goes, or a follow-up waits (RunnerTests).
  var busy: Bool { current != nil || followUpWaiting }

  /// One request, from the top of perform() ([started]), with the stamp
  /// Dart's budgets count from ([stamp], AppDelegate.stampBackgroundLaunch's
  /// format). Never throws.
  ///
  /// A request that had to wait asks again whether Chopstats is on screen
  /// before it starts an engine (review, 2026-11-28): CheckNewPhotos.check
  /// asked at the top of perform(), up to [followUpLatestStart] earlier,
  /// and this run's activation observers do not exist yet, so a user who
  /// opened Chopstats meanwhile got a run beside the open app's own
  /// catch-up, and a line saying the open app checks photos itself.
  /// Between this check and the observers nothing can run: both are on
  /// the main actor with no suspension between them.
  ///
  /// SPIKE BUILD (2026-11-29): [trigger] is the run's (Dart's
  /// BackgroundTrigger: 'shortcuts', or 'reminder' for the mealtime
  /// reminder's button, MealtimeSpike.swift), handed to Dart with whether
  /// protected data is off as the engine starts ('trigger=…', 'locked=1'
  /// or 'locked=0' after the stamp); [onSpike] hears the steps Dart sends
  /// for the spike log.
  func request(
    started: Date, stamp: String, trigger: String = "shortcuts",
    onSpike: (([String: Any]) -> Void)? = nil
  ) async -> Result {
    if current != nil || env.refreshGoing() {
      guard !followUpWaiting else { return .busy }
      followUpWaiting = true
      let latest = started.addingTimeInterval(Self.followUpLatestStart)
      var cancelled = false
      while current != nil || env.refreshGoing() {
        if env.now() >= latest { break }
        if !(await env.sleep(0.25)) {
          cancelled = true
          break
        }
      }
      followUpWaiting = false
      if cancelled { return .cancelled }
      if current != nil || env.refreshGoing() { return .busy }
      if env.appOnScreen() { return .appOnScreen }
    }
    return await start(started: started, stamp: stamp, trigger: trigger, onSpike: onSpike)
  }

  /// SPIKE BUILD: ends the run going now, at once, as iOS's cancellation
  /// does (the mealtime reminder's background task expired), when it is
  /// the one [stamp] started. Nothing when none goes, or another's does.
  func cancel(stamp: String) {
    if let run = current, run.stamp == stamp { finish(run, .cancelled) }
  }

  /// One run's state; only touched on the main thread.
  @MainActor
  private final class Run {
    let started: Date
    var engine: HeadlessScanEngine?
    var continuation: CheckedContinuation<Result, Never>?
    var result: Result?
    var observers: [NSObjectProtocol] = []
    /// SPIKE BUILD: hears Dart's 'spike' calls; [stamp] names the run
    /// ([cancel]).
    var onSpike: (([String: Any]) -> Void)?
    var stamp = ""
    init(started: Date) { self.started = started }
  }

  private func start(
    started: Date, stamp: String, trigger: String, onSpike: (([String: Any]) -> Void)?
  ) async -> Result {
    // A request whose task was cancelled before this starts no engine
    // (iOS review, 2026-11-29: a mealtime tap whose background task iOS
    // could not grant still made one).
    if Task.isCancelled { return .cancelled }
    // SPIKE BUILD: as the engine starts, not as the request came: a
    // follow-up may have waited up to [followUpLatestStart] (iOS review,
    // 2026-11-29).
    let locked = !env.protectedDataAvailable()
    var args = [stamp]
    if trigger != "shortcuts" { args.append("trigger=\(trigger)") }
    args.append("locked=\(locked ? 1 : 0)")
    let run = Run(started: started)
    run.onSpike = onSpike
    run.stamp = stamp
    current = run
    // Before the engine exists: a refresh engine iOS creates from here on
    // finds it before this run's Dart has written anything.
    env.defaults.set(stamp, forKey: Self.intentRunDefaultsKey)
    // As workmanager's runs stamp theirs (AppDelegate's registrant
    // callback). Dart takes this run's start from its entry point's
    // argument, which no other run can overwrite.
    AppDelegate.stampBackgroundLaunch(env.defaults, now: started)
    let engine = env.makeEngine()
    run.engine = engine
    let began = engine.start(
      entrypoint: Self.entrypoint, libraryURI: Self.libraryURI, args: args,
      channel: Self.channelName
    ) { [weak self, weak run] method, arguments, reply in
      MainActor.assumeIsolated {
        guard let self = self, let run = run else {
          reply(nil)
          return
        }
        self.handle(run, method: method, arguments: arguments, reply: reply)
      }
    }
    guard began else {
      finish(run, .notStarted)
      return .notStarted
    }
    // The app's activation and its scene's, whichever UIKit posts first
    // in this app's scene life cycle; Dart takes the first and ignores the
    // rest.
    run.observers = [UIApplication.didBecomeActiveNotification, UIScene.didActivateNotification]
      .map { name in
        env.notifications.addObserver(forName: name, object: nil, queue: .main) { [weak run] _ in
          MainActor.assumeIsolated { run?.engine?.send("appOnScreen") }
        }
      }
    let left = started.addingTimeInterval(Self.backstop).timeIntervalSince(env.now())
    env.after(left) { [weak self, weak run] in
      guard let self = self, let run = run else { return }
      self.finish(run, .timedOut)
    }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Result, Never>) in
        if let result = run.result {
          continuation.resume(returning: result)
        } else {
          run.continuation = continuation
        }
      }
    } onCancel: {
      Task { @MainActor [weak self, weak run] in
        guard let self = self, let run = run else { return }
        self.finish(run, .cancelled)
      }
    }
  }

  private func handle(
    _ run: Run, method: String, arguments: Any?, reply: @escaping (Any?) -> Void
  ) {
    switch method {
    case "onScreen":
      reply(env.appOnScreen())
    case "spike":
      // SPIKE BUILD: a step of the run, for the spike log.
      reply(nil)
      run.onSpike?((arguments as? [String: Any]) ?? [:])
    case "done":
      reply(nil)
      // Answered, then destroyed once this handler has returned.
      let result: Result = Answer(arguments).map { .answered($0) } ?? .failed
      finish(run, result, fromHandler: true)
    default:
      reply(FlutterMethodNotImplemented)
    }
  }

  /// Ends [run] with [result], once: the engine is destroyed on the main
  /// thread, the flag removed, and the request answered, in that order.
  private func finish(_ run: Run, _ result: Result, fromHandler: Bool = false) {
    guard run.result == nil else { return }
    run.result = result
    for observer in run.observers {
      env.notifications.removeObserver(observer)
    }
    run.observers = []
    let end: @MainActor () -> Void = { [weak self] in
      run.engine?.destroy()
      run.engine = nil
      if let self = self {
        if self.current === run { self.current = nil }
        self.env.defaults.removeObject(forKey: Self.intentRunDefaultsKey)
      }
      let continuation = run.continuation
      run.continuation = nil
      continuation?.resume(returning: result)
    }
    if fromHandler {
      env.after(0, end)
    } else {
      end()
    }
  }

  /// Whether iOS's own refresh run, whose engine workmanager created at
  /// [startedAt], is still going: less than [refreshEngineMaxAge] ago, it
  /// has not said it skipped ([refreshSkippedDefaultsKey], at or after
  /// [startedAt] less 2 s), and the newest run entry (Dart's
  /// 'background.runs_v1', newest first) is not that run's finished one.
  /// An entry that cannot be read says nothing either way, and the age
  /// decides.
  ///
  /// A refresh run that found this runner's flag, or another run going,
  /// does nothing and writes no entry (background_glue.dart
  /// runBackgroundScan): before its note (review, 2026-11-28) it counted
  /// as running for all of [refreshEngineMaxAge], and a follow-up that came
  /// meanwhile waited out [followUpLatestStart], then answered busy with
  /// nothing running.
  nonisolated static func refreshGoing(startedAt: Date?, now: Date, defaults: UserDefaults)
    -> Bool
  {
    guard let at = startedAt else { return false }
    let age = now.timeIntervalSince(at)
    guard age >= -1, age < refreshEngineMaxAge else { return false }
    if let text = defaults.string(forKey: refreshSkippedDefaultsKey),
      let skipped = parseInstant(text), skipped.timeIntervalSince(at) >= -2
    {
      return false
    }
    guard let raw = defaults.string(forKey: runsDefaultsKey),
      let data = raw.data(using: .utf8),
      let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
      let newest = list.first,
      let startText = newest["start"] as? String,
      let start = parseInstant(startText)
    else { return true }
    let itsEntry = start.timeIntervalSince(at) >= -2
    let finished = newest["end"] is String
    return !(itsEntry && finished)
  }

  /// shared_preferences' name for Dart's 'background.runs_v1'
  /// (background_runs.dart backgroundRunsPrefsKey).
  nonisolated static let runsDefaultsKey = "flutter.background.runs_v1"

  /// shared_preferences' name for Dart's 'background.refresh_skipped_iso'
  /// (background_glue.dart refreshSkippedPrefsKey): when a refresh run
  /// last did nothing because another run was going.
  nonisolated static let refreshSkippedDefaultsKey = "flutter.background.refresh_skipped_iso"

  /// Reads Dart's toIso8601String (microseconds when it has them) and
  /// AppDelegate.stampBackgroundLaunch's stamps (milliseconds).
  nonisolated static func parseInstant(_ text: String) -> Date? {
    let format = ISO8601DateFormatter()
    format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = format.date(from: text) { return date }
    if let dot = text.firstIndex(of: "."),
      let end = text[text.index(after: dot)...].firstIndex(where: { !$0.isNumber })
    {
      let digits = text[text.index(after: dot)..<end]
      if digits.count > 3 {
        let trimmed = String(text[...dot]) + digits.prefix(3) + text[end...]
        if let date = format.date(from: trimmed) { return date }
      }
    }
    format.formatOptions = [.withInternetDateTime]
    return format.date(from: text)
  }
}

/// The engine a run starts, behind a protocol (RunnerTests fake it).
@MainActor
protocol HeadlessScanEngine: AnyObject {
  /// Starts Dart at [entrypoint] in [libraryURI] with [args], registers
  /// every plugin the app's engines get, and opens [channel], whose calls
  /// go to [onCall] on the main thread. False when the engine would not
  /// start.
  func start(
    entrypoint: String, libraryURI: String, args: [String], channel: String,
    onCall: @escaping (_ method: String, _ arguments: Any?, _ reply: @escaping (Any?) -> Void)
      -> Void
  ) -> Bool
  /// Calls [method] on Dart's side of the channel, with no arguments.
  func send(_ method: String)
  /// Destroys the engine; it is unusable after. Main thread.
  func destroy()
}

/// The real one: a headless FlutterEngine.
@MainActor
final class FlutterHeadlessScanEngine: HeadlessScanEngine {
  private var engine: FlutterEngine?
  private var channel: FlutterMethodChannel?

  func start(
    entrypoint: String, libraryURI: String, args: [String], channel name: String,
    onCall: @escaping (String, Any?, @escaping (Any?) -> Void) -> Void
  ) -> Bool {
    let engine = FlutterEngine(
      name: "dev.calorietracker.intentscan", project: nil, allowHeadlessExecution: true)
    self.engine = engine
    guard
      engine.run(
        withEntrypoint: entrypoint, libraryURI: libraryURI, initialRoute: nil,
        entrypointArgs: args)
    else { return false }
    AppDelegate.registerEnginePlugins(with: engine)
    let channel = FlutterMethodChannel(name: name, binaryMessenger: engine.binaryMessenger)
    channel.setMethodCallHandler { call, result in
      onCall(call.method, call.arguments) { reply in result(reply) }
    }
    self.channel = channel
    return true
  }

  func send(_ method: String) {
    channel?.invokeMethod(method, arguments: nil)
  }

  func destroy() {
    channel?.setMethodCallHandler(nil)
    channel = nil
    engine?.destroyContext()
    engine = nil
  }
}
