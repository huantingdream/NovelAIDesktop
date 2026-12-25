import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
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
      case "close":
        self.close()
        result(nil)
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
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()

    DispatchQueue.main.async {
      NSApp.activate(ignoringOtherApps: true)
      self.makeKeyAndOrderFront(nil)
    }
  }
}
