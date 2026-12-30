import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var bridge: ThumbCtrlBridge?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    bridge = ThumbCtrlBridge(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
