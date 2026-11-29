import Flutter
import Foundation
import UIKit
import UserNotifications
import os

/// SPIKE BUILD ONLY (2026-11-29): an internal TestFlight build, never merged
/// and never submitted. It measures, on the owner's phone, what a tap of a
/// button on a mealtime reminder can do with Chopstats not on screen.
///
/// The reminder (lib/services/report/mealtime_reminders.dart) is a
/// scheduled card in category [categoryId], whose one action, Check photos
/// (检查照片), this file registers at launch, before didFinishLaunching
/// returns. The action has neither the foreground option (iOS hands the tap
/// to the app in the background, without opening it) nor
/// authenticationRequired (no unlock first): what a locked phone can do is
/// the question. flutter_local_notifications replaces every category only
/// when Dart passes some (FlutterLocalNotificationsPlugin.m 22.0.1,
/// configureNotificationCategories), and no Dart code does (a Dart test
/// keeps it so).
///
/// The tap reaches [NotificationCenterProxy], the notification center's
/// delegate: Check photos is handled here ([MealtimeAction]), every other
/// response goes on to the FlutterAppDelegate and its plugins as before
/// (ios/notification-taps, #123). The run is the Check new photos action's
/// own (HeadlessScanRunner.swift, trigger 'reminder'), inside a background
/// task; its Dart answers with the card's line (intent_scan.dart
/// reminderCardLine), and a card that says what happened takes the
/// reminder's place, quietly ([resultId]: not under the reminder's own
/// identifier, which iOS clears as it dismisses the card the button was
/// on, taking a replacement posted meanwhile with it; simulator,
/// 2026-11-29). Every tap is written to the spike log ([logDefaultsKey],
/// read by the diagnostics page) and to the system log; a tap refused
/// before the first unlock after a restart, or in an app never opened, to
/// the system log only (nothing is written in those states, as the action
/// writes nothing there).
enum MealtimeSpike {
  /// MUST equal mealtimeCategoryId (mealtime_reminders.dart).
  static let categoryId = "MEALTIME"
  /// MUST equal mealtimeActionId.
  static let actionId = "CHECK_PHOTOS"
  /// MUST equal mealtimeChannelName.
  static let channelName = "dev.calorietracker/mealtime"
  /// The button's name in Localizable.strings (a test keeps it equal to
  /// app_en.arb's and app_zh.arb's reminderActionCheckPhotos).
  static let actionTitleKey = "mealtimeCheckPhotos"
  /// In the userInfo of a card this file posted.
  static let resultMarkerKey = "chopstats.mealtime.result"
  /// shared_preferences' name for Dart's 'spike.reminder_log_v1'
  /// (spike_log.dart spikeLogPrefsKey).
  static let logDefaultsKey = "flutter.spike.reminder_log_v1"
  static let logKept = 40
  /// shared_preferences' name for Dart's 'background.native_locked'
  /// (background_glue.dart backgroundNativeLockedPrefsKey).
  static let refreshLockDefaultsKey = "flutter.background.native_locked"

  static let log = Logger(subsystem: "dev.calorietracker.calorieTracker", category: "MealtimeSpike")

  /// Whether the app's own engine (the UI's) started in this process
  /// (AppDelegate.didInitializeImplicitFlutterEngine).
  static var appEngineStarted = false

  /// The category with its one action, named [actionTitle].
  static func category(actionTitle: String) -> UNNotificationCategory {
    let action = UNNotificationAction(identifier: actionId, title: actionTitle, options: [])
    return UNNotificationCategory(
      identifier: categoryId, actions: [action], intentIdentifiers: [], options: [])
  }

  /// Registers the category, with the button in [language] (the app's
  /// setting: 'system', 'en', 'zh'). The only categories the app has.
  static func registerCategory(
    language: String, center: UNUserNotificationCenter = .current(), bundle: Bundle = .main
  ) {
    let title = localized(actionTitleKey, language: language, bundle: bundle)
    center.setNotificationCategories([category(actionTitle: title)])
  }

  /// [key] from [bundle]'s Localizable.strings in [language], as
  /// CheckNewPhotos.nativeLine picks it; English when that language has
  /// none; the key itself when neither has.
  static func localized(
    _ key: String, language: String, bundle: Bundle = .main,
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
        let text = table.localizedString(forKey: key, value: nil, table: nil)
        if text != key { return text }
      }
    }
    return key
  }

  /// When this process started (the kernel's record of it), or nil.
  static func processStart() -> Date? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
    let t = info.kp_proc.p_starttime
    return Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000)
  }

  /// Written beside the refresh run's launch stamp (AppDelegate's
  /// workmanager registrant callback): '<stamp>|1' when protected data was
  /// off then (the phone locked), '<stamp>|0' when not.
  static func stampRefreshLock(stamp: String, locked: Bool, defaults: UserDefaults = .standard) {
    defaults.set("\(stamp)|\(locked ? 1 : 0)", forKey: refreshLockDefaultsKey)
  }

  /// Whether a card's userInfo says this file posted it.
  static func isResultCard(_ userInfo: [AnyHashable: Any]) -> Bool {
    userInfo[resultMarkerKey] as? Bool ?? false
  }

  /// The result card's identifier for a tap at [tap] on the card
  /// [requestId] (a reminder's, or an earlier result card's): the
  /// reminder's identifier and the tap's second. Not the reminder's own:
  /// iOS removes the card a button was tapped on as it dismisses it, by
  /// identifier, after the app has been told, and a replacement posted
  /// under it meanwhile went with it (the simulator's log, 2026-11-29:
  /// "removing notification request … on long look dismissal").
  static func resultId(for requestId: String, tap: Date) -> String {
    let base = requestId.components(separatedBy: ".r").first ?? requestId
    return "\(base).r\(Int(tap.timeIntervalSince1970))"
  }

  /// Takes the card [replacing] away if iOS still shows it, and posts the
  /// result card as [id], quietly: no sound, passive (into the list, with
  /// no banner and no screen lighting up), with the button again (a second
  /// tap gets a fresh run). [done] hears the error's domain and code, or
  /// nil.
  static func postResult(
    replacing: String, id: String, body: String,
    center: UNUserNotificationCenter = .current(), done: @escaping (String?) -> Void
  ) {
    center.removeDeliveredNotifications(withIdentifiers: [replacing])
    let content = UNMutableNotificationContent()
    content.body = body
    content.sound = nil
    content.categoryIdentifier = categoryId
    content.threadIdentifier = "mealtime"
    content.userInfo = [resultMarkerKey: true]
    content.interruptionLevel = .passive
    let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
    center.add(request) { error in
      let text = error.map { e -> String in
        let ns = e as NSError
        return "\(ns.domain) \(ns.code)"
      }
      DispatchQueue.main.async { done(text) }
    }
  }

  /// Writes [entry] into the spike log, replacing the one with its 'id',
  /// newest first, at most [logKept]. Never throws.
  static func save(_ entry: [String: Any], defaults: UserDefaults = .standard) {
    guard let id = entry["id"] as? String else { return }
    var list: [[String: Any]] = []
    if let raw = defaults.string(forKey: logDefaultsKey), let data = raw.data(using: .utf8),
      let old = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
    {
      list = old.filter { ($0["id"] as? String) != id }
    }
    list.insert(entry, at: 0)
    if list.count > logKept { list = Array(list.prefix(logKept)) }
    guard JSONSerialization.isValidJSONObject(list),
      let data = try? JSONSerialization.data(withJSONObject: list),
      let text = String(data: data, encoding: .utf8)
    else { return }
    defaults.set(text, forKey: logDefaultsKey)
  }

  static func iso(_ date: Date) -> String { CheckNewPhotos.launchStamp(date) }

  /// [handler], called through the first time only. The app delegate hands
  /// a forwarded response, or a card that came while the app is open, to
  /// every live flutter_local_notifications instance, one per engine
  /// (FlutterEngineManager.m 22.0.1), and each calls the completion
  /// handler: twice while a background run's engine is alive (iOS review,
  /// 2026-11-29).
  static func once(_ handler: @escaping () -> Void) -> () -> Void {
    var called = false
    return {
      guard !called else { return }
      called = true
      handler()
    }
  }

  static func once<T>(_ handler: @escaping (T) -> Void) -> (T) -> Void {
    var called = false
    return { value in
      guard !called else { return }
      called = true
      handler(value)
    }
  }
}

/// The notification center's delegate (spike build): Check photos and this
/// file's own cards here, everything else on to [next], the
/// FlutterAppDelegate, which hands it to the plugins as #123 made it.
final class NotificationCenterProxy: NSObject, UNUserNotificationCenterDelegate {
  weak var next: UNUserNotificationCenterDelegate?

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if MealtimeSpike.isResultCard(notification.request.content.userInfo) {
      // A result card can only come while the app is in the background;
      // should one come with it open, it goes into the list, quietly.
      completionHandler([.list])
      return
    }
    if let next = next,
      next.responds(
        to: #selector(
          UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:)))
    {
      next.userNotificationCenter?(
        center, willPresent: notification,
        withCompletionHandler: MealtimeSpike.once(completionHandler))
    } else {
      completionHandler([])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let r = MealtimeAction.Response(
      action: response.actionIdentifier,
      requestId: response.notification.request.identifier,
      resultCard: MealtimeSpike.isResultCard(response.notification.request.content.userInfo))
    let forward: () -> Void = { [weak self] in
      if let next = self?.next,
        next.responds(
          to: #selector(
            UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:)))
      {
        next.userNotificationCenter?(
          center, didReceive: response,
          withCompletionHandler: MealtimeSpike.once(completionHandler))
      } else {
        completionHandler()
      }
    }
    let work: () -> Void = {
      MainActor.assumeIsolated {
        switch MealtimeAction.decide(r) {
        case .forward: forward()
        case .completeOnly: completionHandler()
        case .run: MealtimeAction.shared.handle(r, completion: completionHandler)
        }
      }
    }
    if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?
  ) {
    next?.userNotificationCenter?(center, openSettingsFor: notification)
  }
}

/// One tap of Check photos: a background task, the run, the result card,
/// the completion handler exactly once, the task ended on every path, and
/// the spike log entry (RunnerTests drive it with fakes).
@MainActor
final class MealtimeAction {
  /// What the handler needs from a response (UNNotificationResponse has
  /// no public initializer, so tests make these).
  struct Response: Equatable {
    var action: String
    var requestId: String
    /// The card is one this file posted (a result card).
    var resultCard: Bool
  }

  enum Decision: Equatable {
    /// Check photos: run the check.
    case run
    /// A tap on a result card itself, or its dismissal: nothing for the
    /// plugin, which knows only its own cards (it would not complete it).
    case completeOnly
    /// Everything else: the plugin's, as before.
    case forward
  }

  static func decide(_ r: Response) -> Decision {
    if r.action == MealtimeSpike.actionId { return .run }
    if r.resultCard { return .completeOnly }
    return .forward
  }

  struct Environment {
    var appState: () -> UIApplication.State
    var protectedDataAvailable: () -> Bool
    var now: () -> Date
    var processStart: () -> Date?
    var appEngineStarted: () -> Bool
    /// Why no run may start now, as the Check new photos action decides it
    /// (CheckNewPhotos.check): before the first unlock after a restart the
    /// app's data cannot be read, and an app never opened has nothing set
    /// up. Nil: a run may start.
    var refusal: () -> CheckNewPhotos.NativeLine?
    /// Begins a background task whose expiration runs [expiration] on the
    /// main thread.
    var beginBackgroundTask: (_ expiration: @escaping () -> Void) -> UIBackgroundTaskIdentifier
    var endBackgroundTask: (UIBackgroundTaskIdentifier) -> Void
    /// The run, from [started] with [stamp]; [step] hears Dart's steps.
    var run:
      (_ started: Date, _ stamp: String, _ step: @escaping ([String: Any]) -> Void) async ->
        HeadlessScanRunner.Result
    /// Ends this tap's run ([stamp]) at once, if it is the one going (the
    /// engine is destroyed); another one's is left alone.
    var cancelRun: (_ stamp: String) -> Void
    /// Posts the result card [id] with [body] in place of the card
    /// [replacing].
    var post:
      (_ replacing: String, _ id: String, _ body: String, _ done: @escaping (String?) -> Void) ->
        Void
    var line: (CheckNewPhotos.NativeLine) -> String
    /// This file's own lines (Localizable.strings, in the app's language).
    var text: (String) -> String
    var save: ([String: Any]) -> Void
    var after: (_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> Void
    /// How long after a Settings test reminder's tap whose run left nothing
    /// waiting its background task is held (unless iOS ends it first), to
    /// see when iOS would: the spike's measure of the time a tap gets
    /// ([holds]). Every other tap's task ends once its card is posted. 0:
    /// none is held.
    var hold: TimeInterval
    /// How long the result card's post may take before the tap is
    /// completed anyway.
    var postTimeout: TimeInterval

    /// Every closure is called on the main thread (the notification
    /// center's delegate calls, iOS's expiration, the runner's channel).
    static var live: Environment {
      Environment(
        appState: { MainActor.assumeIsolated { UIApplication.shared.applicationState } },
        protectedDataAvailable: {
          MainActor.assumeIsolated { UIApplication.shared.isProtectedDataAvailable }
        },
        now: { Date() },
        processStart: { MealtimeSpike.processStart() },
        appEngineStarted: { MealtimeSpike.appEngineStarted },
        refusal: {
          switch CheckNewPhotos.dataState(preferences: CheckNewPhotos.preferencesFile()) {
          case .lockedSinceRestart: return .locked
          case .readable, .neverWritten:
            return CheckNewPhotos.appWasOpened(.standard) ? nil : .openOnce
          }
        },
        beginBackgroundTask: { expiration in
          MainActor.assumeIsolated {
            UIApplication.shared.beginBackgroundTask(withName: "MealtimeCheckPhotos") {
              expiration()
            }
          }
        },
        endBackgroundTask: { id in
          MainActor.assumeIsolated { UIApplication.shared.endBackgroundTask(id) }
        },
        run: { started, stamp, step in
          await HeadlessScanRunner.shared.request(
            started: started, stamp: stamp, trigger: "reminder", onSpike: step)
        },
        cancelRun: { stamp in
          MainActor.assumeIsolated { HeadlessScanRunner.shared.cancel(stamp: stamp) }
        },
        post: { replacing, id, body, done in
          MealtimeSpike.postResult(replacing: replacing, id: id, body: body, done: done)
        },
        line: { CheckNewPhotos.nativeLine($0, language: CheckNewPhotos.appLanguage(.standard)) },
        text: { MealtimeSpike.localized($0, language: CheckNewPhotos.appLanguage(.standard)) },
        save: { MealtimeSpike.save($0) },
        after: { delay, work in
          DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay)) {
            MainActor.assumeIsolated { work() }
          }
        },
        hold: 120,
        postTimeout: 3)
    }
  }

  static let shared = MealtimeAction()

  private let env: Environment
  init(_ env: Environment = .live) { self.env = env }

  /// One tap's state.
  final class Tap {
    let tap: Date
    let requestId: String
    /// The result card's identifier (MealtimeSpike.resultId).
    var resultId: String { MealtimeSpike.resultId(for: requestId, tap: tap) }
    var entry: [String: Any]
    var steps: [[String: Any]] = []
    var task: UIBackgroundTaskIdentifier = .invalid
    /// The Swift task awaiting the run.
    var runTask: Task<Void, Never>?
    var completion: (() -> Void)?
    var completed = false
    var ended = false
    /// Whether the spike log may keep this tap: not where nothing may be
    /// written (the refusals).
    var persist = true
    /// The new meals the run saved so far, from Dart's steps.
    var savedSoFar: Int {
      steps.filter {
        ($0["event"] as? String) == "photo_end" && ($0["verdict"] as? String) == "saved"
      }.count
    }
    init(tap: Date, requestId: String, entry: [String: Any]) {
      self.tap = tap
      self.requestId = requestId
      self.entry = entry
    }
  }

  /// The taps not over yet (RunnerTests).
  private(set) var going: [Tap] = []

  func handle(_ r: Response, completion: @escaping () -> Void) {
    let tap = env.now()
    let stamp = MealtimeSpike.iso(tap)
    let state = env.appState()
    var entry: [String: Any] = [
      "id": stamp, "tap": stamp,
      "card": r.resultCard ? "result" : (r.requestId.hasPrefix("93") ? "test" : "reminder"),
      "state": CheckNewPhotos.stateName(state),
    ]
    if let start = env.processStart() {
      entry["process_ms"] = Int((max(0, tap.timeIntervalSince(start)) * 1000).rounded())
    }
    entry["app_engine"] = env.appEngineStarted()
    // Protected data off: the phone is locked (about 10 s after a lock
    // with a passcode). On does not prove it unlocked.
    let locked = !env.protectedDataAvailable()
    entry["locked"] = locked
    let t = Tap(tap: tap, requestId: r.requestId, entry: entry)
    t.completion = completion
    MealtimeSpike.log.notice(
      "tap \(stamp, privacy: .public): \(CheckNewPhotos.stateName(state), privacy: .public), protected data off \(locked, privacy: .public), process \((entry["process_ms"] as? Int) ?? -1, privacy: .public) ms"
    )
    guard state == .background else {
      // The open app checks photos itself.
      t.entry["run"] = "app_on_screen"
      complete(t)
      return
    }
    // As the action: nothing read or written before the first unlock
    // after a restart, or in an app never opened (CheckNewPhotos.check).
    // No run, and no spike log entry either (iOS and data reviews,
    // 2026-11-29): a preferences write while they cannot be read, or the
    // first 'flutter.' key of an app never opened, which AppSettings.load
    // would take for an earlier launch. The card says why, and the system
    // log keeps the tap. Completed once iOS has the card.
    if let refusal = env.refusal() {
      t.persist = false
      t.entry["run"] = "refused_\(refusal.rawValue)"
      MealtimeSpike.log.notice(
        "tap \(stamp, privacy: .public) refused: \(refusal.rawValue, privacy: .public)")
      postResult(t, env.line(refusal)) { [weak self] in self?.complete(t) }
      return
    }
    going.append(t)
    let id = env.beginBackgroundTask { [weak self, weak t] in
      MainActor.assumeIsolated {
        guard let self = self, let t = t else { return }
        self.expired(t)
      }
    }
    t.task = id
    // iOS asks for the task asynchronously and calls the expiration when it
    // cannot grant it (beginBackgroundTask's page), maybe before this
    // returned: the identifier it hands back is ended here, once (iOS
    // review, 2026-11-29).
    if t.ended, id != .invalid { env.endBackgroundTask(id) }
    t.entry["bg_task"] = id != .invalid
    save(t)
    t.runTask = Task { @MainActor [weak self] in
      guard let self = self else { return }
      // Nothing once iOS's expiration came first: it completed the tap
      // and ended the task (iOS review, 2026-11-29: the run still started
      // an engine). Nor once Chopstats came to the screen in the main
      // thread turn since the check above, before the runner's own
      // observers exist (data review): the open app checks photos itself.
      guard !t.completed, !Task.isCancelled else { return }
      guard self.env.appState() == .background else {
        self.answered(t, .appOnScreen)
        return
      }
      let result = await self.env.run(tap, stamp) { [weak self, weak t] step in
        MainActor.assumeIsolated {
          guard let self = self, let t = t else { return }
          self.step(t, step)
        }
      }
      self.answered(t, result)
    }
  }

  private func step(_ t: Tap, _ step: [String: Any]) {
    t.steps.append(step)
    t.entry["steps"] = t.steps
    save(t)
    let event = step["event"] as? String ?? "?"
    let verdict = step["verdict"] as? String ?? ""
    let ms = (step["ms"] as? NSNumber)?.intValue ?? -1
    MealtimeSpike.log.notice(
      "tap \(t.entry["id"] as? String ?? "", privacy: .public) step \(event, privacy: .public) \(verdict, privacy: .public) \(ms, privacy: .public) ms"
    )
  }

  private func answered(_ t: Tap, _ result: HeadlessScanRunner.Result) {
    let kind = Self.kind(result)
    guard !t.completed else {
      // iOS ended the task first: the card and the handler are done.
      t.entry["late_run"] = kind
      save(t)
      return
    }
    t.entry["run"] = kind
    if case .answered(let a) = result {
      t.entry["stop"] = a.stop ?? NSNull()
      t.entry["meals"] = a.meals
      t.entry["waiting"] = a.waiting
    }
    let hold = holds(t, result)
    if hold { t.entry["held"] = true }
    MealtimeSpike.log.notice(
      "tap \(t.entry["id"] as? String ?? "", privacy: .public) run \(kind, privacy: .public)")
    postResult(t, cardLine(result, saved: t.savedSoFar)) { [weak self] in
      guard let self = self else { return }
      self.complete(t)
      if hold { self.endAfterHold(t) } else { self.end(t) }
    }
  }

  /// Whether [t]'s task is held after its card, to see when iOS ends it:
  /// only a tap on the Settings test reminder whose run answered with no
  /// photo waiting. A held task's time is the next tap's too (the process
  /// is never suspended in between: on the simulator a tap 31 s after one
  /// ended with it), and a second tap whose photo was mid-analysis at that
  /// end had its engine destroyed and its photo stuck for 20 to 30 minutes
  /// (iOS review, 2026-11-29). A reminder's, a result card's, or one that
  /// left photos waiting ("Tap Check photos again") ends with its card.
  private func holds(_ t: Tap, _ result: HeadlessScanRunner.Result) -> Bool {
    guard env.hold > 0, t.entry["card"] as? String == "test",
      case .answered(let a) = result
    else { return false }
    return a.waiting == 0
  }

  /// Posts [body] as [t]'s result card in its card's place, then calls
  /// [finish] once: when iOS has the card, or after [postTimeout], unless
  /// the tap was completed first (iOS's expiration).
  private func postResult(_ t: Tap, _ body: String, then finish: @escaping @MainActor () -> Void) {
    t.entry["line"] = body
    t.entry["result_id"] = t.resultId
    env.post(t.requestId, t.resultId, body) { [weak self] error in
      MainActor.assumeIsolated {
        guard let self = self, !t.completed else { return }
        t.entry["posted"] = MealtimeSpike.iso(self.env.now())
        if let error = error { t.entry["post_error"] = error }
        finish()
      }
    }
    env.after(env.postTimeout) {
      guard !t.completed else { return }
      t.entry["post_error"] = "timeout"
      finish()
    }
  }

  /// iOS's expiration: the run is stopped at once, a card says the check
  /// ran out of time (after a meal it logged, if it did), the handler is
  /// completed, and the task ended, all before this returns. A run that
  /// had answered keeps its own card, which is on its way (data review,
  /// 2026-11-29: "ran out of time" replaced "Lunch logged …").
  private func expired(_ t: Tap) {
    t.entry["expired"] = MealtimeSpike.iso(env.now())
    MealtimeSpike.log.notice("tap \(t.entry["id"] as? String ?? "", privacy: .public) EXPIRED")
    if !t.completed {
      // A run waiting behind another check is cancelled with its task;
      // one going is ended at once. Another tap's or the action's run is
      // left alone.
      t.runTask?.cancel()
      env.cancelRun(t.entry["id"] as? String ?? "")
      if t.entry["line"] == nil {
        let line = outOfTimeLine(saved: t.savedSoFar)
        t.entry["line"] = line
        t.entry["result_id"] = t.resultId
        env.post(t.requestId, t.resultId, line) { _ in }
      }
      complete(t)
    }
    end(t)
  }

  /// The spike log's entry for [t], where one may be written.
  private func save(_ t: Tap) {
    if t.persist { env.save(t.entry) }
  }

  /// The completion handler, once; the entry saved.
  private func complete(_ t: Tap) {
    guard !t.completed else { return }
    t.completed = true
    t.entry["completed"] = MealtimeSpike.iso(env.now())
    save(t)
    let done = t.completion
    t.completion = nil
    done?()
  }

  private func endAfterHold(_ t: Tap) {
    let left = t.tap.addingTimeInterval(env.hold).timeIntervalSince(env.now())
    if left <= 0 {
      end(t)
    } else {
      env.after(left) { [weak self] in self?.end(t) }
    }
  }

  /// The background task, ended once.
  private func end(_ t: Tap) {
    guard !t.ended else { return }
    t.ended = true
    t.entry["ended"] = MealtimeSpike.iso(env.now())
    save(t)
    going.removeAll { $0 === t }
    if t.task != .invalid { env.endBackgroundTask(t.task) }
  }

  /// "Ran out of time", or, when the run had saved [saved] new meals by
  /// then, that a meal was logged before it did.
  func outOfTimeLine(saved: Int) -> String {
    saved > 0 ? env.text("reminderOutOfTimeAfterMeal") : env.line(.outOfTime)
  }

  /// The result card's line: Dart's card line, else the action's own line
  /// for how the runner ended ([saved]: the new meals Dart's steps said it
  /// saved before the end).
  func cardLine(_ result: HeadlessScanRunner.Result, saved: Int = 0) -> String {
    switch result {
    case .answered(let a): return a.card ?? a.line
    case .busy: return env.line(.busy)
    case .appOnScreen: return env.line(.appOpen)
    case .notStarted: return env.line(.notStarted)
    case .timedOut, .cancelled: return outOfTimeLine(saved: saved)
    case .failed: return env.line(.error)
    }
  }

  static func kind(_ result: HeadlessScanRunner.Result) -> String {
    switch result {
    case .answered: return "answered"
    case .busy: return "busy"
    case .appOnScreen: return "app_on_screen"
    case .notStarted: return "not_started"
    case .timedOut: return "timed_out"
    case .cancelled: return "cancelled"
    case .failed: return "failed"
    }
  }
}

/// `dev.calorietracker/mealtime` (spike build; Dart side:
/// mealtime_reminders.dart): `ensureCategory {language}` registers the
/// category again with the button in that language. Registered for every
/// engine (AppDelegate.registerAppPlugins).
final class MealtimeSpikePlugin: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: MealtimeSpike.channelName, binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(MealtimeSpikePlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "ensureCategory":
      let language = (call.arguments as? [String: Any])?["language"] as? String ?? "system"
      MealtimeSpike.registerCategory(language: language)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
