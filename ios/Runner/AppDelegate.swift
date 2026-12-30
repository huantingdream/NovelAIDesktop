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
      case "excludeRecovery":
        guard let path = call.arguments as? String else {
          result(FlutterError(code: "path", message: nil, details: nil))
          return
        }
        do {
          var directory = URL(fileURLWithPath: path, isDirectory: true)
          var values = URLResourceValues()
          values.isExcludedFromBackup = true
          try directory.setResourceValues(values)
          result(nil)
        } catch {
          result(FlutterError(code: "backup", message: nil, details: nil))
        }
      case "getStorageKey":
        DeviceStorageKey.handle(call.arguments, result: result)
      case "openSideStore":
        guard let raw = call.arguments as? String,
              let url = Self.sideStoreLink(raw) else {
          result("failed")
          return
        }
        DispatchQueue.main.async {
          guard UIApplication.shared.canOpenURL(url) else {
            result("unavailable")
            return
          }
          UIApplication.shared.open(url, options: [:]) { ok in
            result(ok ? "opened" : "failed")
          }
        }
      case "openUrl":
        guard let raw = call.arguments as? String,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              !(url.host?.isEmpty ?? true) else {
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
      case "readImages":
        ImageClipboardReader.read(result: result)
      case "copyPng":
        guard let png = call.arguments as? FlutterStandardTypedData,
              UIImage(data: png.data) != nil else {
          result(false)
          return
        }
        // Assign the original data rather than re-encoding a UIImage.
        let board = UIPasteboard.general
        board.setData(png.data, forPasteboardType: "public.png")
        result(board.hasImages)
      case "shareText", "shareBook", "shareExport":
        let item: Any
        if call.method == "shareExport" {
          guard let path = call.arguments as? String,
                let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            result(false)
            return
          }
          let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
          let folder = file.deletingLastPathComponent()
          let root = documents.resolvingSymlinksInPath().appendingPathComponent("NovelAI/Output")
          guard folder.deletingLastPathComponent().path == root.path,
                ["Backups", "Exports", "Scripts", "Stories"].contains(folder.lastPathComponent),
                ["json", "story", "scenario", "lorebook", "naiv4vibe", "naiv4vibebundle",
                 "md", "txt", "naiscript"].contains(file.pathExtension.lowercased()),
                (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            result(false)
            return
          }
          item = file
        } else if call.method == "shareBook" {
          guard let name = call.arguments as? String,
                !name.isEmpty, !name.contains("/"), !name.contains("\\"),
                let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            result(false)
            return
          }
          let folder = documents.resolvingSymlinksInPath().appendingPathComponent("Books", isDirectory: true)
          let file = folder.appendingPathComponent(name)
          guard ["txt", "md", "epub", "mp3", "png"].contains(file.pathExtension.lowercased()),
                file.resolvingSymlinksInPath().path == file.path,
                (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            result(false)
            return
          }
          item = file
        } else {
          guard let args = call.arguments as? [String: Any],
                let text = args["text"] as? String,
                !text.isEmpty else {
            result(false)
            return
          }
          item = ShareTextItemSource(text: text, subject: args["subject"] as? String)
        }
        DispatchQueue.main.async {
          guard let presenter = Self.topViewController() else {
            result(false)
            return
          }
          let controller = UIActivityViewController(
            activityItems: [item],
            applicationActivities: nil
          )
          if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
              x: presenter.view.bounds.midX,
              y: presenter.view.bounds.midY,
              width: 1,
              height: 1
            )
            popover.permittedArrowDirections = []
          }
          presenter.present(controller, animated: true) {
            result(true)
          }
        }
      case "openPath", "revealFile":
        result(false)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func sideStoreLink(_ raw: String) -> URL? {
    guard let link = URLComponents(string: raw), link.scheme == "sidestore",
          link.user == nil, link.password == nil, link.port == nil,
          link.path.isEmpty, link.fragment == nil,
          let items = link.queryItems, items.count == 1, items[0].name == "url",
          let target = items[0].value else { return nil }
    switch link.host {
    case "source":
      guard target == "https://raw.githubusercontent.com/huantingdream/NovelAIDesktop/update-feeds/sidestore.json" else {
        return nil
      }
    case "install":
      let ipa = #"^https://github\.com/huantingdream/NovelAIDesktop/releases/download/v[0-9]+\.[0-9]+\.[0-9]+/NovelAI-Studio-iOS-unsigned\.ipa\z"#
      guard target.range(of: ipa, options: .regularExpression) != nil else { return nil }
    default:
      return nil
    }
    return link.url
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
      payload["httpProxy"] = spec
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
      payload["httpsProxy"] = spec
      if payload["proxy"] == nil {
        payload["proxy"] = spec
      }
      payload["enabled"] = true
    }

    if let exceptions = cfDict["ExceptionsList"] as? [String], !exceptions.isEmpty {
      payload["bypass"] = exceptions.joined(separator: ",")
    }

    return payload
  }

  private static func topViewController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    guard var top = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
            ?? scene?.windows.first?.rootViewController else {
      return nil
    }
    while let presented = top.presentedViewController {
      top = presented
    }
    return top
  }
}

private final class ShareTextItemSource: NSObject, UIActivityItemSource {
  private let text: String
  private let subject: String?

  init(text: String, subject: String?) {
    self.text = text
    self.subject = subject
  }

  func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
    return text
  }

  func activityViewController(
    _ activityViewController: UIActivityViewController,
    itemForActivityType activityType: UIActivity.ActivityType?
  ) -> Any? {
    return text
  }

  func activityViewController(
    _ activityViewController: UIActivityViewController,
    subjectForActivityType activityType: UIActivity.ActivityType?
  ) -> String {
    return subject ?? ""
  }
}
