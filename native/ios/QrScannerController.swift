import AVFoundation
import UIKit

final class QrScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let capture = AVCaptureSession()
    private let captureQueue = DispatchQueue(label: "ArcadiaPro.QrScanner", qos: .userInitiated)
    private let onResult: (String?) -> Void
    private var preview: AVCaptureVideoPreviewLayer?
    private var observer: NSObjectProtocol?
    private var requested = false
    private var finished = false

    init(title: String, onResult: @escaping (String?) -> Void) {
        self.onResult = onResult
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel,
                                                            target: self, action: #selector(cancel))
        let layer = AVCaptureVideoPreviewLayer(session: capture)
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        preview = layer
        observer = NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification,
                                                           object: capture, queue: .main) { [weak self] _ in
            self?.complete(nil)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
        guard let orientation = view.window?.windowScene?.interfaceOrientation,
              let connection = preview?.connection, connection.isVideoOrientationSupported else { return }
        switch orientation {
        case .portrait: connection.videoOrientation = .portrait
        case .portraitUpsideDown: connection.videoOrientation = .portraitUpsideDown
        case .landscapeLeft: connection.videoOrientation = .landscapeLeft
        case .landscapeRight: connection.videoOrientation = .landscapeRight
        default: break
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !requested else { return }
        requested = true
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: startCapture()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted { self?.startCapture() } else { self?.complete(nil) }
                }
            }
        default: complete(nil)
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        captureQueue.async { [capture] in capture.stopRunning() }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func startCapture() {
        guard !finished else { return }
        captureQueue.async { [weak self] in
            guard let self else { return }
            guard self.configureCapture() else {
                DispatchQueue.main.async { [weak self] in self?.complete(nil) }
                return
            }
            self.capture.startRunning()
            DispatchQueue.main.async { [weak self] in self?.view.setNeedsLayout() }
        }
    }

    private func configureCapture() -> Bool {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        capture.beginConfiguration()
        defer { capture.commitConfiguration() }
        let output = AVCaptureMetadataOutput()
        guard capture.canAddInput(input) else { return false }
        capture.addInput(input)
        guard capture.canAddOutput(output) else { return false }
        capture.addOutput(output)
        guard output.availableMetadataObjectTypes.contains(.qr) else { return false }
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        return true
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        let candidates = Set(objects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue })
        if candidates.count == 1, let text = candidates.first, !text.isEmpty { complete(text) }
    }

    @objc private func cancel() {
        guard !finished else { return }
        finished = true
        dismiss(animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func complete(_ text: String?) {
        guard !finished else { return }
        finished = true
        dismiss(animated: !UIAccessibility.isReduceMotionEnabled) { [onResult] in onResult(text) }
    }
}
