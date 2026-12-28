import Cocoa
import FlutterMacOS
import Sparkle

/// The Flutter update dialog owns discovery and task checks. Only an explicit
/// user action starts Sparkle, with a release-specific feed rather than "latest".
@MainActor
final class SparkleUpdates: NSObject, SPUUpdaterDelegate {
  private let channel: FlutterMethodChannel
  private var completion: FlutterResult?
  private var targetVersion = ""
  private var archiveSize: Int64 = 0
  private var started = false
  private var blocked = false
  private var releaseURL: String {
    "https://github.com/huantingdream/NovelAIDesktop/releases/download/v\(targetVersion)"
  }

  private lazy var updater: SPUUpdater = {
    let driver = InstallDriver(hostBundle: .main, delegate: nil)
    driver.owner = self
    return SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
  }()

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "novelai_desktop/sparkle", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "start" else { result(FlutterMethodNotImplemented); return }
      guard let self, self.completion == nil,
            let args = call.arguments as? [String: Any],
            let version = args["version"] as? String,
            version.range(of: #"\A[0-9]+\.[0-9]+\.[0-9]+\z"#, options: .regularExpression) != nil,
            let size = args["size"] as? Int64, size > 0, size <= 256 * 1024 * 1024 else {
        result("unavailable")
        return
      }
      self.targetVersion = version
      self.archiveSize = size
      self.blocked = false
      do {
        if !self.started {
          try self.updater.start()
          self.started = true
        }
        guard self.updater.canCheckForUpdates else { result("unavailable"); return }
        self.completion = result
        self.updater.checkForUpdates()
      } catch {
        result("unavailable")
      }
    }
  }

  func feedURLString(for updater: SPUUpdater) -> String? {
    "\(releaseURL)/appcast.xml"
  }

  func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem,
               updateCheck: SPUUpdateCheck) throws {
    guard completion != nil, item.displayVersionString == targetVersion,
          item.fileURL?.absoluteString == "\(releaseURL)/NovelAI-Desktop-macOS.zip",
          item.contentLength == archiveSize else {
      throw CocoaError(.fileReadCorruptFile)
    }
  }

  func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
               error: Error?) {
    let reply = completion
    completion = nil
    reply?(blocked ? "blocked" : (error == nil ? "finished" : "unavailable"))
  }

  /// Check again at the actual install decision. A sync or save error may
  /// have appeared while Sparkle was downloading. At this stage .skip cancels
  /// the staged install, without skipping this version in future checks.
  private final class InstallDriver: SPUStandardUserDriver {
    weak var owner: SparkleUpdates?

    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
      super.showReady { [weak self] choice in
        guard choice == .install else { reply(choice); return }
        guard let owner = self?.owner, owner.completion != nil else { reply(.skip); return }
        owner.channel.invokeMethod("prepareInstall", arguments: owner.targetVersion) { response in
          let ready = response as? Bool == true && owner.completion != nil
          owner.blocked = !ready
          reply(ready ? .install : .skip)
        }
      }
    }
  }
}
