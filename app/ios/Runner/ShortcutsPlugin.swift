import Flutter
import UIKit

/// The app icon's quick actions (touch and hold): Info.plist lists them
/// (UIApplicationShortcutItems), InfoPlist.strings names them in Chinese.
///
/// Channel `dev.calorietracker/shortcuts` (Dart side:
/// lib/services/app_shortcuts.dart):
///   take → String | nil
///     the type of the quick action the user picked, once
///   picked, sent to Dart
///     one was picked: Dart takes it
///
/// One that starts the app comes with the scene's connection, before Dart
/// runs, and waits here until Dart asks. Registered for the app's own engine
/// only (AppDelegate.didInitializeImplicitFlutterEngine): a background run
/// has no scene.
final class ShortcutsPlugin: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
  static let channelName = "dev.calorietracker/shortcuts"

  private var channel: FlutterMethodChannel?
  private var picked: String?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: channelName, binaryMessenger: registrar.messenger())
    let plugin = ShortcutsPlugin()
    plugin.channel = channel
    registrar.addMethodCallDelegate(plugin, channel: channel)
    registrar.addSceneDelegate(plugin)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "take":
      result(picked)
      picked = nil
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// The quick action that started the app.
  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    guard let item = connectionOptions?.shortcutItem else { return false }
    pick(item)
    return true
  }

  /// One picked while the app is in the background.
  func windowScene(
    _ windowScene: UIWindowScene,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) -> Bool {
    pick(shortcutItem)
    completionHandler(true)
    return true
  }

  func pick(_ item: UIApplicationShortcutItem) {
    picked = item.type
    channel?.invokeMethod("picked", arguments: nil)
  }
}
