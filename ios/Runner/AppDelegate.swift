import CFNetwork
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "novelai_desktop/window",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "openUrl":
        guard let raw = call.arguments as? String,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
          result(false)
          return
        }
        DispatchQueue.main.async {
          UIApplication.shared.open(url, options: [:]) { ok in
            result(ok)
          }
        }
      case "getSystemProxy":
        result(Self.readSystemProxySettings())
      case "openPath", "revealFile":
        result(false)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func readSystemProxySettings() -> [String: Any] {
    guard let cfDict = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
      return ["enabled": false]
    }
    var payload: [String: Any] = ["enabled": false]

    let httpEnabled = (cfDict["HTTPEnable"] as? NSNumber)?.intValue == 1
    if httpEnabled,
       let host = cfDict["HTTPProxy"] as? String,
       !host.isEmpty,
       let port = (cfDict["HTTPPort"] as? NSNumber)?.intValue,
       port > 0 {
      let spec = "\(host):\(port)"
      payload["http"] = spec
      payload["proxy"] = spec
      payload["enabled"] = true
    }

    let httpsEnabled = (cfDict["HTTPSEnable"] as? NSNumber)?.intValue == 1
    if httpsEnabled,
       let host = cfDict["HTTPSProxy"] as? String,
       !host.isEmpty,
       let port = (cfDict["HTTPSPort"] as? NSNumber)?.intValue,
       port > 0 {
      let spec = "\(host):\(port)"
      payload["https"] = spec
      if payload["proxy"] == nil {
        payload["proxy"] = spec
      }
      payload["enabled"] = true
    }

    return payload
  }
}
