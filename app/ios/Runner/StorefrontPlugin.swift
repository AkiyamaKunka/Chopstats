import Flutter
import StoreKit

/// Which country's App Store this iPhone uses, for the mainland edition
/// (lib/core/mainland_edition.dart).
///
/// Channel `dev.calorietracker/storefront` (Dart side:
/// lib/services/store/storefront.dart):
///   country → String | nil
///     the App Store's country as StoreKit names it, in three letters
///     ("CHN"); nil when StoreKit has none
///
/// Nothing else is read. Registered for both engines
/// (AppDelegate.registerAppPlugins): the app asks when it starts and each
/// time the user comes back to it, a background run once.
final class StorefrontPlugin: NSObject, FlutterPlugin {
  static let channelName = "dev.calorietracker/storefront"

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: channelName, binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(StorefrontPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "country":
      // On the main thread, where Flutter takes its replies.
      Task { @MainActor in
        result(await Storefront.current?.countryCode)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
