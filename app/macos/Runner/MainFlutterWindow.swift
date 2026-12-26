import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.minSize = NSSize(width: 940, height: 560)
    self.setContentSize(NSSize(width: 1200, height: 780))
    self.center()

    disableCoreDumps()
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

    let paymentFeedback = FlutterMethodChannel(
      name: "xyz.zafe/payment_feedback",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    paymentFeedback.setMethodCallHandler { call, result in
      guard call.method == "play", let args = call.arguments as? [String: Any],
        let moment = args["moment"] as? String
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(PaymentSounds.shared.play(moment, sound: args["sound"] as? Bool ?? true))
    }

    let power = FlutterMethodChannel(
      name: "xyz.zafe/power",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    for moment in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
      NSWorkspace.shared.notificationCenter.addObserver(
        forName: moment, object: nil, queue: .main
      ) { _ in power.invokeMethod("sleep", arguments: nil) }
    }

    super.awakeFromNib()
  }
}

final class PaymentSounds {
  static let shared = PaymentSounds()

  private static let moments: Set<String> = ["approve", "ready", "sent", "received", "failed"]
  private var sounds: [String: NSSound] = [:]

  func play(_ moment: String, sound: Bool) -> Bool {
    guard Self.moments.contains(moment) else { return false }
    guard sound, let player = load(moment) else { return true }
    player.stop()
    player.play()
    return true
  }

  private func load(_ moment: String) -> NSSound? {
    if let cached = sounds[moment] { return cached }
    guard
      let url = Bundle.main.url(
        forResource: "pay_\(moment)", withExtension: "wav", subdirectory: "sounds"),
      let loaded = NSSound(contentsOf: url, byReference: false)
    else { return nil }
    sounds[moment] = loaded
    return loaded
  }
}

private func disableCoreDumps() {
  var none = rlimit(rlim_cur: 0, rlim_max: 0)
  setrlimit(RLIMIT_CORE, &none)
}
