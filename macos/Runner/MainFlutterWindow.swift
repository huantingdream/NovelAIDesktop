import CFNetwork
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private var closeToTray = true

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard closeToTray else { return true }
    // Keep the Flutter view alive. Dock activation unhides the same window.
    NSApp.hide(nil)
    return false
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let defaultSize = NSSize(width: 1360, height: 840)
    self.contentViewController = flutterViewController
    self.setContentSize(defaultSize)
    self.minSize = NSSize(width: 980, height: 660)
    self.title = "NovelAI Desktop"
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask.insert(.fullSizeContentView)
    self.isMovableByWindowBackground = false
    self.backgroundColor = NSColor(red: 0.04, green: 0.045, blue: 0.06, alpha: 1.0)
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(
      name: "novelai_desktop/window",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "startDragging":
        if let event = NSApp.currentEvent {
          self.performDrag(with: event)
        }
        result(nil)
      case "toggleMaximize":
        self.performZoom(nil)
        result(self.isZoomed)
      case "minimize":
        self.miniaturize(nil)
        result(nil)
      case "setCloseToTray":
        self.closeToTray = call.arguments as? Bool ?? true
        result(nil)
      case "close":
        result(nil)
        NSApp.terminate(nil)
      case "openUrl":
        if let raw = call.arguments as? String, let url = URL(string: raw) {
          result(NSWorkspace.shared.open(url))
        } else {
          result(false)
        }
      case "openPath":
        if let path = call.arguments as? String, !path.isEmpty {
          result(NSWorkspace.shared.open(URL(fileURLWithPath: path)))
        } else {
          result(false)
        }
      case "revealFile":
        if let path = call.arguments as? String, !path.isEmpty {
          NSWorkspace.shared.activateFileViewerSelecting([
            URL(fileURLWithPath: path)
          ])
          result(true)
        } else {
          result(false)
        }
      case "getSystemProxy":
        result(Self.readSystemProxySettings())
      case "copyPng":
        guard let png = call.arguments as? FlutterStandardTypedData,
              let image = NSImage(data: png.data), image.isValid else {
          result(false)
          return
        }
        let item = NSPasteboardItem()
        guard item.setData(png.data, forType: .png) else {
          result(false)
          return
        }
        // Older AppKit editors may request only TIFF.
        if let tiff = image.tiffRepresentation {
          item.setData(tiff, forType: .tiff)
        }
        let board = NSPasteboard.general
        board.clearContents()
        result(board.writeObjects([item]))
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
    self.delegate = self

    DispatchQueue.main.async {
      NSApp.activate(ignoringOtherApps: true)
      self.makeKeyAndOrderFront(nil)
    }
  }

  private static func readSystemProxySettings() -> [String: String] {
    guard
      let raw = CFNetworkCopySystemProxySettings()?.takeRetainedValue()
        as? [String: Any]
    else {
      return ["httpsProxy": "", "httpProxy": "", "bypass": ""]
    }

    func extractProxy(enableKey: CFString, hostKey: CFString, portKey: CFString) -> String {
      let enabled = (raw[enableKey as String] as? NSNumber)?.intValue ?? 0
      guard enabled != 0,
        let host = raw[hostKey as String] as? String,
        !host.isEmpty
      else {
        return ""
      }
      let port = (raw[portKey as String] as? NSNumber)?.intValue ?? 0
      return port > 0 ? "\(host):\(port)" : host
    }

    let httpsProxy = extractProxy(
      enableKey: kCFNetworkProxiesHTTPSEnable,
      hostKey: kCFNetworkProxiesHTTPSProxy,
      portKey: kCFNetworkProxiesHTTPSPort
    )
    let httpProxy = extractProxy(
      enableKey: kCFNetworkProxiesHTTPEnable,
      hostKey: kCFNetworkProxiesHTTPProxy,
      portKey: kCFNetworkProxiesHTTPPort
    )
    let exceptions =
      (raw[kCFNetworkProxiesExceptionsList as String] as? [String]) ?? []

    return [
      "httpsProxy": httpsProxy,
      "httpProxy": httpProxy,
      "bypass": exceptions.joined(separator: ","),
    ]
  }
}
