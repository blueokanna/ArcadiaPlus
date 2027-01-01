import Darwin
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
struct ArcadiaApp: App {
    var body: some Scene {
        WindowGroup { ArcadiaScreen() }
    }
}

private struct ArcadiaScreen: View {
    @Environment(\.locale) private var locale
    @State private var failure: String?

    var body: some View {
        ArcadiaHost { failure = $0 }
            .ignoresSafeArea()
            .alert("ArcadiaPro", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button(locale.identifier.hasPrefix("zh") ? "关闭" : "Close", role: .cancel) { failure = nil }
            } message: {
                Text(failure ?? "")
            }
    }
}

private struct ArcadiaHost: UIViewControllerRepresentable {
    let onFailure: (String) -> Void

    func makeUIViewController(context: Context) -> ArcadiaController {
        let controller = ArcadiaController()
        controller.onFailure = onFailure
        return controller
    }

    func updateUIViewController(_ controller: ArcadiaController, context: Context) {
        controller.onFailure = onFailure
    }
}

private let engineWake = Notification.Name("ArcadiaPro.Wake")

private func engineChanged(_ key: UInt64) {
    DispatchQueue.main.async {
        NotificationCenter.default.post(name: engineWake, object: NSNumber(value: key))
    }
}

private final class ArcadiaController: UIViewController, UIDocumentPickerDelegate {
    var onFailure: ((String) -> Void)?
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
                semantics: { [weak self] in self?.readSemantics() },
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
        let action = arcadia_app_input(handle, kind, x, y)
        if kind == 2 { read() } else { canvas?.invalidateCanvas() }
        handleAction(action)
    }

    private func activate(_ token: String) {
        guard active, let handle else { return }
        let action = token.withCString { arcadia_app_action(handle, $0) }
        read()
        handleAction(action)
    }

    private func handleAction(_ action: Int32) {
        switch action {
        case 1: pickDocument()
        case 7: pickDocument(imagesOnly: true)
        case 8: scanQr()
        case 2: promptSubscription()
        case 3:
            guard let handle else { return }
            (UIPasteboard.general.string ?? "").withCString { arcadia_app_import_clipboard(handle, $0) }
            read()
        case 4:
            guard let handle, let text = arcadia_app_take_clipboard(handle) else { return }
            defer { arcadia_string_free(text) }
            UIPasteboard.general.string = String(cString: text)
        default: break
        }
    }

    private func scanQr() {
        guard presentedViewController == nil else { return }
        let chinese = Locale.autoupdatingCurrent.languageCode == "zh"
        let scanner = QrScannerController(title: chinese ? "扫描二维码" : "Scan QR code") { [weak self] text in
            guard let self, let handle = self.handle else { return }
            if let text, !text.utf8.contains(0) {
                text.withCString { arcadia_app_scan_qr(handle, $0) }
            } else {
                arcadia_app_scan_qr(handle, nil)
            }
            self.read()
        }
        let navigation = UINavigationController(rootViewController: scanner)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func promptSubscription() {
        guard presentedViewController == nil else { return }
        let chinese = Locale.autoupdatingCurrent.languageCode == "zh"
        let dialog = UIAlertController(title: chinese ? "订阅网址" : "Subscription URL", message: nil, preferredStyle: .alert)
        dialog.addTextField { field in
            field.placeholder = "https://"
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        dialog.addAction(UIAlertAction(title: chinese ? "取消" : "Cancel", style: .cancel))
        dialog.addAction(UIAlertAction(title: chinese ? "导入" : "Import", style: .default) { [weak self, weak dialog] _ in
            guard let self, let handle else { return }
            (dialog?.textFields?.first?.text ?? "").withCString { arcadia_app_import_subscription(handle, $0) }
            read()
        })
        present(dialog, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func readSemantics() -> Data? {
        guard let handle, let bytes = arcadia_app_semantics(handle) else { return nil }
        defer { arcadia_string_free(bytes) }
        return Data(bytes: bytes, count: strlen(bytes))
    }

    private func pickDocument(imagesOnly: Bool = false) {
        guard presentedViewController == nil else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: imagesOnly ? [.png, .jpeg] : [.item], asCopy: false)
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
        onFailure?(message)
    }

    deinit {
        nextRead?.cancel()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        canvas?.setActive(false)
        if let handle { arcadia_app_close(handle) }
    }
}
