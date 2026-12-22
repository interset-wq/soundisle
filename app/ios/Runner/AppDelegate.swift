import Flutter
import UIKit

#if canImport(MusicCore)
import MusicCore
#endif

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let channelName = "app.soundisle/backend"
  private var platformTools: PlatformTools?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let toolsRegistrar = engineBridge.pluginRegistry.registrar(forPlugin: "PlatformTools") {
      platformTools = PlatformTools(messenger: toolsRegistrar.messenger())
    }
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MusicCoreBridge") else {
      return
    }
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "start":
        self.startCore(call: call, result: result)
      case "stop":
        self.stopCore(result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func startCore(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard
      let args = call.arguments as? [String: Any],
      let dataDir = args["dataDir"] as? String,
      let token = args["token"] as? String
    else {
      result(FlutterError(code: "bad_args", message: "dataDir and token are required", details: nil))
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try FileManager.default.createDirectory(
          atPath: dataDir,
          withIntermediateDirectories: true,
          attributes: nil
        )
        #if canImport(MusicCore)
        // gomobile exports C functions, so Go's (int, error) result arrives as
        // an out-parameter plus a boolean success flag and NSError pointer.
        var port: Int = 0
        var startError: NSError?
        if !MobileStart(dataDir, token, &port, &startError) {
          throw startError ?? NSError(
            domain: "app.soundisle",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "音乐核心启动失败"]
          )
        }
        DispatchQueue.main.async {
          result(Int(port))
        }
        #else
        throw NSError(
          domain: "app.soundisle",
          code: -1,
          userInfo: [NSLocalizedDescriptionKey: "音乐核心未集成：请先运行 scripts/build_mobile_core.sh ios 生成 MusicCore.xcframework"]
        )
        #endif
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "core_error", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func stopCore(result: FlutterResult) {
    #if canImport(MusicCore)
    var stopError: NSError?
    _ = MobileStop(&stopError)
    #endif
    result(true)
  }
}
