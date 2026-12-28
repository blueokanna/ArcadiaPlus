import Flutter
import Network
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  private let paths = AppNetworkObserver()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    paths.start()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

// This monitor follows the app's own sockets. A packet tunnel extension would
// need its own observer and engine in the extension process.
private final class AppNetworkObserver {
  private let monitor = NWPathMonitor()
  private let queue = DispatchQueue(label: "com.blueokanna.arcadiaplus.network")
  private var previous: NWPath?
  private var latest: NWPath?

  func start() {
    monitor.pathUpdateHandler = { [weak self] path in
      guard let self = self else { return }
      guard self.previous != nil else {
        self.previous = path
        return
      }

      let scheduled = self.latest != nil
      self.latest = path
      if scheduled { return }
      self.queue.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
        guard let self = self, let current = self.latest else { return }
        self.latest = nil
        if self.previous != current {
          self.previous = current
          _ = arcadia_network_changed()
        }
      }
    }
    monitor.start(queue: queue)
  }

  deinit {
    monitor.cancel()
  }
}
