import AVFoundation
import CFNetwork
import Cocoa
import FlutterMacOS
import ServiceManagement
import UserNotifications

private final class CompletionNotifications: NSObject, UNUserNotificationCenterDelegate {
  var showWindow: (() -> Void)?

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    var options: UNNotificationPresentationOptions = [.banner, .list]
    if notification.request.content.sound != nil { options.insert(.sound) }
    completion(options)
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completion: @escaping () -> Void
  ) {
    DispatchQueue.main.async {
      if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
        self.showWindow?()
      }
      completion()
    }
  }

  func notify(_ options: [String: Any], result: @escaping FlutterResult) {
    guard let count = options["count"] as? Int, count > 0 else {
      result(false)
      return
    }
    let sound = options["sound"] as? Bool ?? false
    guard options["notify"] as? Bool == true else {
      if sound { NSSound.beep() }
      result(sound)
      return
    }
    let content = UNMutableNotificationContent()
    content.title = "NovelAI Desktop"
    if options["zh"] as? Bool == false {
      content.body = count == 1 ? "Generated 1 image." : "Generated \(count) images."
    } else {
      content.body = "已生成 \(count) 张图片。"
    }
    if sound { content.sound = .default }
    let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
      guard granted else {
        DispatchQueue.main.async { result(false) }
        return
      }
      center.add(request) { error in
        DispatchQueue.main.async { result(error == nil) }
      }
    }
  }
}

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private var sparkleUpdates: SparkleUpdates?
  private var archiveAccess: URL?
  private static let archiveKey = "NovelAIDesktop.ArchiveFolderV1"

  private func archiveFolder(_ path: String, selected: Bool) -> String? {
    let prefs = UserDefaults.standard
    if path.isEmpty {
      archiveAccess?.stopAccessingSecurityScopedResource()
      archiveAccess = nil
      prefs.removeObject(forKey: Self.archiveKey)
      return ""
    }
    do {
      let url: URL
      var stale = false
      if selected {
        // NSOpenPanel extended the sandbox, but file_selector hands Dart
        // only a path. Resolve a real scoped URL before starting access.
        let selectedURL = URL(fileURLWithPath: path, isDirectory: true)
        let data = try selectedURL.bookmarkData(options: [.withSecurityScope],
                                                includingResourceValuesForKeys: nil, relativeTo: nil)
        url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                      relativeTo: nil, bookmarkDataIsStale: &stale)
      } else {
        guard let record = prefs.dictionary(forKey: Self.archiveKey),
              record["path"] as? String == path, let data = record["bookmark"] as? Data else {
          // Pre-bookmark versions stored only a path. Do not assume access.
          return FileManager.default.isWritableFile(atPath: path) ? path : nil
        }
        url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                      relativeTo: nil, bookmarkDataIsStale: &stale)
      }
      guard url.startAccessingSecurityScopedResource() else { return nil }
      var keep = false
      defer { if !keep { url.stopAccessingSecurityScopedResource() } }
      guard FileManager.default.isWritableFile(atPath: url.path) else { return nil }
      if selected || stale || url.path != path {
        let data = try url.bookmarkData(options: [.withSecurityScope],
                                        includingResourceValuesForKeys: nil, relativeTo: nil)
        prefs.set(["path": url.path, "bookmark": data], forKey: Self.archiveKey)
      }
      archiveAccess?.stopAccessingSecurityScopedResource()
      archiveAccess = url
      keep = true
      return url.path
    } catch { return nil }
  }

  private var closeToTray = true
  private var statusItem: NSStatusItem?
  private var appliedSavedFrame = false
  private var rememberWindow = false
  private var changingFullScreen = false
  private var normalFrame = NSRect.zero
  private static let layoutKey = "NovelAIDesktop.WindowLayoutV1"
  private static let minimizeKey = "NovelAIDesktop.StartMinimized"
  private var startupApplied = false
  private var speechPlayer: AVAudioPlayer?
  private let completionNotifications = CompletionNotifications()

  private static func loginItemStatus(_ enable: Bool? = nil) -> String {
    #if NOVELAI_RELEASE_BUILD
    guard #available(macOS 13.0, *) else { return "unsupported" }
    let service = SMAppService.mainApp
    if let enable = enable {
      do {
        if enable && service.status == .notRegistered {
          try service.register()
        } else if !enable && (service.status == .enabled || service.status == .requiresApproval) {
          try service.unregister()
        }
      } catch {
        return service.status == .requiresApproval ? "blocked" : "unavailable"
      }
    }
    switch service.status {
    case .enabled: return "enabled"
    case .requiresApproval: return "blocked"
    case .notRegistered: return "disabled"
    case .notFound: return "unavailable"
    @unknown default: return "unavailable"
    }
    #else
    return "development"
    #endif
  }

  // AppKit frames use points, including on Retina displays. Store offsets
  // from the usable top-left corner, not desktop-global pixel coordinates.
  private struct WindowLayout: Codable {
    let display: Int
    let left: CGFloat
    let top: CGFloat
    let width: CGFloat
    let height: CGFloat
    let maximized: Bool
  }

  private static func displayID(_ display: NSScreen) -> Int {
    let key = NSDeviceDescriptionKey("NSScreenNumber")
    return (display.deviceDescription[key] as? NSNumber)?.intValue ?? -1
  }

  private func configureWindow(_ preferences: [String: Any]) {
    let minimized = preferences["startMinimized"] as? Bool ?? false
    UserDefaults.standard.set(minimized, forKey: Self.minimizeKey)
    if !startupApplied {
      startupApplied = true
      if minimized && !isMiniaturized { miniaturize(nil) }
      if !minimized && isMiniaturized { showMainWindow(nil) }
    }
    closeToTray = preferences["closeToTray"] as? Bool ?? true
    configureStatusItem(
      enabled: preferences["alwaysShowTrayIcon"] as? Bool ?? true,
      zh: preferences["zh"] as? Bool ?? true
    )
    let remember = preferences["rememberWindow"] as? Bool ?? true
    if !remember {
      UserDefaults.standard.removeObject(forKey: Self.layoutKey)
      // The Flutter state file is authoritative if an old native record
      // survived an interrupted preference write.
      if appliedSavedFrame { _ = applyWindowLayout(nil) }
    }
    appliedSavedFrame = false
    rememberWindow = remember
    if remember { scheduleLayoutSave() }
  }

  private func configureStatusItem(enabled: Bool, zh: Bool) {
    guard enabled else {
      if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }
      statusItem = nil
      return
    }
    let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    statusItem = item
    if let icon = NSApp.applicationIconImage?.copy() as? NSImage {
      icon.size = NSSize(width: 16, height: 16)
      item.button?.image = icon
    } else {
      item.button?.title = "N"
    }
    item.button?.toolTip = "NovelAI Desktop"
    let menu = NSMenu()
    menu.addItem(withTitle: zh ? "显示主窗口" : "Show window",
                 action: #selector(showMainWindow(_:)), keyEquivalent: "").target = self
    menu.addItem(.separator())
    menu.addItem(withTitle: zh ? "退出" : "Quit",
                 action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
    item.menu = menu
  }

  @objc private func showMainWindow(_ sender: Any?) {
    NSApp.unhide(nil)
    if isMiniaturized { deminiaturize(nil) }
    NSApp.activate(ignoringOtherApps: true)
    makeKeyAndOrderFront(nil)
  }

  private func loadWindowLayout() -> WindowLayout? {
    guard let data = UserDefaults.standard.data(forKey: Self.layoutKey),
          let saved = try? JSONDecoder().decode(WindowLayout.self, from: data),
          saved.width > 0, saved.height > 0 else { return nil }
    return saved
  }

  private func applyWindowLayout(_ saved: WindowLayout?) -> Bool {
    guard !styleMask.contains(.fullScreen), !changingFullScreen else { return false }
    let match = saved.flatMap { layout in
      NSScreen.screens.first { Self.displayID($0) == layout.display }
    }
    guard let display = match ?? screen ?? NSScreen.main else { return false }
    let area = display.visibleFrame
    guard area.width > 0, area.height > 0 else { return false }
    let width = min(area.width, max(minSize.width, saved?.width ?? 1360))
    let height = min(area.height, max(minSize.height, saved?.height ?? 840))
    let maxX = area.width - width
    let maxY = area.height - height
    let left = match == nil ? maxX / 2 : min(maxX, max(0, saved?.left ?? 0))
    let top = match == nil ? maxY / 2 : min(maxY, max(0, saved?.top ?? 0))
    normalFrame = NSRect(x: area.minX + left, y: area.maxY - top - height,
                         width: width, height: height)
    setFrame(normalFrame, display: true)
    if saved?.maximized == true && !isZoomed { zoom(nil) }
    return true
  }

  private func scheduleLayoutSave() {
    guard rememberWindow, !inLiveResize, !changingFullScreen else { return }
    let save = #selector(saveWindowLayout(_:))
    NSObject.cancelPreviousPerformRequests(withTarget: self, selector: save, object: nil)
    perform(save, with: nil, afterDelay: 0.35)
  }

  @objc private func saveWindowLayout(_ sender: Any? = nil) {
    guard rememberWindow, !isMiniaturized, !changingFullScreen,
          !styleMask.contains(.fullScreen), let display = screen else { return }
    let maximized = isZoomed
    if !maximized { normalFrame = frame }
    let area = display.visibleFrame
    let layout = WindowLayout(
      display: Self.displayID(display),
      left: normalFrame.minX - area.minX, top: area.maxY - normalFrame.maxY,
      width: normalFrame.width, height: normalFrame.height, maximized: maximized
    )
    if let data = try? JSONEncoder().encode(layout) {
      UserDefaults.standard.set(data, forKey: Self.layoutKey)
    }
  }

  func windowDidMove(_ notification: Notification) { scheduleLayoutSave() }
  func windowDidResize(_ notification: Notification) { scheduleLayoutSave() }
  func windowDidEndLiveResize(_ notification: Notification) { saveWindowLayout() }
  func windowWillMiniaturize(_ notification: Notification) { saveWindowLayout() }
  func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
    if !isZoomed { normalFrame = frame }
    return true
  }
  func windowWillEnterFullScreen(_ notification: Notification) {
    saveWindowLayout()
    changingFullScreen = true
  }
  func windowDidExitFullScreen(_ notification: Notification) {
    changingFullScreen = false
    scheduleLayoutSave()
  }
  func windowDidFailToEnterFullScreen(_ window: NSWindow) {
    changingFullScreen = false
  }
  @objc private func applicationWillQuit(_ notification: Notification) {
    saveWindowLayout()
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    saveWindowLayout()
    guard closeToTray else {
      // Let Flutter finish or cancel the exit before destroying the window.
      NSApp.terminate(nil)
      return false
    }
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
    self.isRestorable = false
    normalFrame = frame
    NotificationCenter.default.addObserver(
      self, selector: #selector(applicationWillQuit(_:)),
      name: NSApplication.willTerminateNotification, object: nil
    )

    RegisterGeneratedPlugins(registry: flutterViewController)

    completionNotifications.showWindow = { [weak self] in self?.showMainWindow(nil) }
    UNUserNotificationCenter.current().delegate = completionNotifications
    let speech = FlutterMethodChannel(
      name: "novelai_desktop/speech",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    speech.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(false); return }
      switch call.method {
      case "play":
        self.speechPlayer?.stop()
        self.speechPlayer = nil
        guard let data = call.arguments as? FlutterStandardTypedData, !data.data.isEmpty,
              let player = try? AVAudioPlayer(data: data.data, fileTypeHint: AVFileType.mp3.rawValue),
              player.prepareToPlay(), player.play() else {
          result(false)
          return
        }
        self.speechPlayer = player
        result(true)
      case "stop":
        self.speechPlayer?.stop()
        self.speechPlayer = nil
        result(true)
      case "isPlaying":
        let playing = self.speechPlayer?.isPlaying ?? false
        if !playing { self.speechPlayer = nil }
        result(playing)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    sparkleUpdates = SparkleUpdates(messenger: flutterViewController.engine.binaryMessenger)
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
      case "writeAtomicExport":
        guard let args = call.arguments as? [String: Any],
              let path = args["path"] as? String, !path.isEmpty,
              let bytes = args["bytes"] as? FlutterStandardTypedData else {
          result(FlutterError(code: "export", message: "Invalid export", details: nil))
          return
        }
        let data = bytes.data
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            DispatchQueue.main.async { result(nil) }
          } catch {
            DispatchQueue.main.async {
              result(FlutterError(code: "export", message: "Export failed", details: nil))
            }
          }
        }
      case "getStorageKey":
        DeviceStorageKey.handle(call.arguments, result: result)
      case "showWindow":
        self.showMainWindow(nil)
        result(nil)
      case "selectArchiveFolder", "restoreArchiveFolder":
        guard let path = call.arguments as? String else { result(nil); return }
        result(self.archiveFolder(path, selected: call.method == "selectArchiveFolder"))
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
      case "setWindowPreferences":
        self.configureWindow(call.arguments as? [String: Any] ?? [:])
        result(nil)
      case "getStartupStatus":
        result(Self.loginItemStatus())
      case "setStartupEnabled":
        result(Self.loginItemStatus(call.arguments as? Bool))
      case "openStartupSettings":
        if #available(macOS 13.0, *) {
          SMAppService.openSystemSettingsLoginItems()
          result(true)
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.users?LoginItems") {
          result(NSWorkspace.shared.open(url))
        } else {
          result(false)
        }
      case "notifyGenerationComplete":
        self.completionNotifications.notify(call.arguments as? [String: Any] ?? [:], result: result)
      case "resetWindow":
        let reset = self.applyWindowLayout(nil)
        if reset {
          UserDefaults.standard.removeObject(forKey: Self.layoutKey)
          self.scheduleLayoutSave()
        }
        result(reset)
      case "isMaximized":
        result(self.isZoomed)
      case "close":
        result(nil)
        NSApp.terminate(nil)
      case "openUrl":
        if let raw = call.arguments as? String,
           let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
           let scheme = url.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           !(url.host?.isEmpty ?? true) {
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
      case "readImages":
        ImageClipboardReader.read(result: result)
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
    // Apply the normal frame before activation, without waiting for Flutter
    // to finish loading the rest of the user's preferences.
    let saved = loadWindowLayout()
    appliedSavedFrame = applyWindowLayout(saved) && saved != nil

    DispatchQueue.main.async {
      if UserDefaults.standard.bool(forKey: Self.minimizeKey) {
        if !self.isMiniaturized { self.miniaturize(nil) }
      } else {
        NSApp.activate(ignoringOtherApps: true)
        self.makeKeyAndOrderFront(nil)
      }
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
