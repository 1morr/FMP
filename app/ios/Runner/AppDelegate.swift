import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var backgroundTime: BackgroundTime?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FmpBackgroundTime") {
      backgroundTime = BackgroundTime(messenger: registrar.messenger())
    }
  }
}

/// 等網路時沒有聲音，系統會凍結背景中的 App：先要一段背景時間，用完告訴 Dart
/// （lib/platform/background_time.dart）。App 在前景時不會用完。
final class BackgroundTime {
  private let channel: FlutterMethodChannel
  private var task = UIBackgroundTaskIdentifier.invalid

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "fmp/background_time", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "begin":
        self?.begin()
        result(nil)
      case "end":
        self?.end()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func begin() {
    end()
    task = UIApplication.shared.beginBackgroundTask(withName: "Wait for the network") {
      [weak self] in
      guard let self else { return }
      // 等 Dart 停到暫停、更新過鎖定畫面再交還；不回的話也得在系統動手前交還。
      let current = self.task
      self.channel.invokeMethod("expired", arguments: nil) { _ in self.finish(current) }
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.finish(current) }
    }
  }

  private func end() {
    finish(task)
  }

  private func finish(_ id: UIBackgroundTaskIdentifier) {
    guard id != .invalid, id == task else { return }
    task = .invalid
    UIApplication.shared.endBackgroundTask(id)
  }
}
