import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.minSize = NSSize(width: 400, height: 600)
    self.setContentSize(NSSize(width: 1200, height: 780))
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    let secureScreen = FlutterMethodChannel(
      name: "xyz.zafe/secure_screen",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    secureScreen.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setSecure", let secure = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.sharingType = secure ? .none : .readOnly
      result(nil)
    }

    super.awakeFromNib()
  }
}
