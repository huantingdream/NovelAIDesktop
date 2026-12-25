import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let defaultSize = NSSize(width: 1280, height: 800)
    self.contentViewController = flutterViewController
    self.setContentSize(defaultSize)
    self.minSize = NSSize(width: 960, height: 640)
    self.title = "NovelAI Desktop"
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
