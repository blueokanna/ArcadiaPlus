import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var appearanceObserver: NSKeyValueObservation?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    FlutterMethodChannel(
      name: "com.arcadiaplus/appearance",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { call, result in
      guard call.method == "wallpaperPath" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let image = NSScreen.main.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
      result(image?.isFileURL == true ? image?.path : nil)
    }

    super.awakeFromNib()
    appearanceObserver = NSApplication.shared.observe(\.effectiveAppearance, options: [.initial, .new]) { app, _ in
      let dark = app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      app.applicationIconImage = dark ? NSImage(named: "AppIconDark") : nil
    }
  }
}
