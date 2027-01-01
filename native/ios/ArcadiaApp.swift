import Darwin
import UIKit
import UniformTypeIdentifiers

@main
final class ArcadiaApp: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = ArcadiaController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}

private let engineWake = Notification.Name("ArcadiaPro.Wake")

private func engineChanged(_ key: UInt64) {
    DispatchQueue.main.async {
        NotificationCenter.default.post(name: engineWake, object: NSNumber(value: key))
    }
}

private final class ArcadiaController: UIViewController, UIDocumentPickerDelegate {
    private let key = UInt64.random(in: 1...UInt64.max)
    private var handle: OpaquePointer?
    private var canvas: VulkanView?
    private var active = false
    private var failure = false
    private var dark = false
    private var nextRead: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []

    override var preferredStatusBarStyle: UIStatusBarStyle { dark ? .lightContent : .darkContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        if let directory = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true) {
            handle = directory.path.withCString { arcadia_app_open($0, key, engineChanged) }
        }
        if let handle {
            let canvas = VulkanView(app: handle, input: { [weak self] kind, x, y in self?.input(kind, x, y) },
                activate: { [weak self] in self?.activate($0) },
                back: { [weak self] in self?.back() ?? false },
                onError: { [weak self] in self?.showFailure() })
            canvas.frame = view.bounds
            canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(canvas)
            self.canvas = canvas
        }
        let notifications = NotificationCenter.default
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.willResignActiveNotification,
                     UIAccessibility.reduceMotionStatusDidChangeNotification, NSLocale.currentLocaleDidChangeNotification] {
            observers.append(notifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                self?.configure(active: note.name != UIApplication.willResignActiveNotification && UIApplication.shared.applicationState == .active)
            })
        }
        observers.append(notifications.addObserver(forName: engineWake, object: nil, queue: .main) { [weak self] note in
            guard let self, (note.object as? NSNumber)?.uint64Value == self.key else { return }
            self.read()
        })
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        configure(active: UIApplication.shared.applicationState == .active)
        if handle == nil { showFailure() }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        configure(active: active)
    }

    private func configure(active: Bool) {
        self.active = active
        if !active { nextRead?.cancel(); nextRead = nil }
        guard let handle else { return }
        Locale.autoupdatingCurrent.identifier.withCString {
            arcadia_app_environment(handle, traitCollection.userInterfaceStyle == .dark,
                                    UIAccessibility.isReduceMotionEnabled, $0)
        }
        if !active { _ = arcadia_app_input(handle, 3, 0, 0) }
        canvas?.setActive(active)
        read()
    }

    private func read() {
        guard active, let handle else { return }
        nextRead?.cancel()
        nextRead = nil
        let delay = arcadia_app_poll(handle)
        let dark = arcadia_app_dark(handle)
        if self.dark != dark { self.dark = dark; setNeedsStatusBarAppearanceUpdate() }
        canvas?.invalidateCanvas()
        if delay >= 0 {
            let item = DispatchWorkItem { [weak self] in self?.read() }
            nextRead = item
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Int(delay)), execute: item)
        }
    }

    private func back() -> Bool {
        guard let handle, arcadia_app_back(handle) else { return false }
        read()
        return true
    }

    private func input(_ kind: Int32, _ x: Float, _ y: Float) {
        guard active, let handle else { return }
        let choose = arcadia_app_input(handle, kind, x, y)
        if kind == 2 { read() } else { canvas?.invalidateCanvas() }
        if choose { pickDocument() }
    }

    private func activate(_ token: String) {
        guard active, let handle else { return }
        let choose = token.withCString { arcadia_app_action(handle, $0) }
        read()
        if choose { pickDocument() }
    }

    private func pickDocument() {
        guard presentedViewController == nil else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: false)
        picker.delegate = self
        present(picker, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            let fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
                guard let path else { return -1 }
                return open(path, O_RDONLY | O_CLOEXEC)
            }
            if scoped { url.stopAccessingSecurityScopedResource() }
            DispatchQueue.main.async { [weak self] in
                guard let self, let handle = self.handle else {
                    if fd >= 0 { close(fd) }
                    return
                }
                url.lastPathComponent.withCString { arcadia_app_import(handle, fd, $0) }
                self.read()
            }
        }
    }

    private func showFailure() {
        guard !failure else { return }
        failure = true
        let chinese = Locale.autoupdatingCurrent.languageCode == "zh"
        let message = handle == nil
            ? (chinese ? "无法启动应用内核。" : "The application engine could not start.")
            : (chinese ? "Vulkan 无法绘制当前窗口。" : "Vulkan could not render this surface.")
        let alert = UIAlertController(title: "ArcadiaPro", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: chinese ? "关闭" : "Close", style: .cancel))
        present(alert, animated: false)
    }

    deinit {
        nextRead?.cancel()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        canvas?.setActive(false)
        if let handle { arcadia_app_close(handle) }
    }
}
