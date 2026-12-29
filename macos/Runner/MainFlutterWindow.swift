import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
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
  }
}
