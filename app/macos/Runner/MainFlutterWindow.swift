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

    SigningHooks.shared.start()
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

final class SigningHooks {
  static let shared = SigningHooks()

  private typealias VoidFn = @convention(c) () -> Void
  private typealias ArmFn = @convention(c) (UInt8) -> Void

  private var wipe: VoidFn?
  private var wake: VoidFn?
  private var observers: [NSObjectProtocol] = []

  func start() {
    guard observers.isEmpty else { return }
    var none = rlimit(rlim_cur: 0, rlim_max: 0)
    setrlimit(RLIMIT_CORE, &none)
    let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
    wipe = dlsym(everywhere, "zafe_signing_wipe").map { unsafeBitCast($0, to: VoidFn.self) }
    wake = dlsym(everywhere, "zafe_signing_wake").map { unsafeBitCast($0, to: VoidFn.self) }
    let arm = dlsym(everywhere, "zafe_signing_hooks").map { unsafeBitCast($0, to: ArmFn.self) }
    let center = NSWorkspace.shared.notificationCenter
    observers.append(
      center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) {
        [weak self] _ in self?.wipe?()
      })
    observers.append(
      center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) {
        [weak self] _ in self?.wake?()
      })
    arm?(wipe != nil && wake != nil ? 1 : 0)
  }
}
