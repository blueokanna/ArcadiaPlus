import QuartzCore
import UIKit

private final class DrawState: @unchecked Sendable {
    let layer: CAMetalLayer
    let handle: OpaquePointer

    init?(app: OpaquePointer, layer: CAMetalLayer) {
        guard let handle = arcadia_ios_canvas_open(app, Unmanaged.passUnretained(layer).toOpaque()) else { return nil }
        self.layer = layer
        self.handle = handle
    }
}

private final class FrameTarget: NSObject {
    weak var view: VulkanView?
    @objc func draw(_ link: CADisplayLink) { view?.frame() }
}

private struct Semantics: Decodable {
    struct Node: Decodable {
        let label: String
        let token: String?
        let enabled: Bool
        let selected: Bool
        let heading: Bool
        let bounds: [CGFloat]
    }
    let nodes: [Node]
    let scroll_back: Bool
    let scroll_forward: Bool
}

private final class CanvasElement: UIAccessibilityElement {
    var activate: (() -> Bool)?
    override func accessibilityActivate() -> Bool { activate?() ?? false }
}

final class VulkanView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    private let queue = DispatchQueue(label: "app.arcadiapro.vulkan", qos: .userInteractive)
    private let app: OpaquePointer
    private let input: (Int32, Float, Float) -> Void
    private let activate: (String) -> Void
    private let back: () -> Bool
    private let onError: () -> Void
    private var state: DrawState?
    private var link: CADisplayLink?
    private var active = false
    private var outstanding = false
    private var dirty = false
    private var failed = false
    private weak var pointer: UITouch?
    private var semantics: Semantics?
    private var elements: [CanvasElement]?

    init(app: OpaquePointer, input: @escaping (Int32, Float, Float) -> Void, activate: @escaping (String) -> Void,
         back: @escaping () -> Bool, onError: @escaping () -> Void) {
        self.app = app
        self.input = input
        self.activate = activate
        self.back = back
        self.onError = onError
        super.init(frame: .zero)
        if let layer = layer as? CAMetalLayer { state = DrawState(app: app, layer: layer) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(app:input:activate:back:onError:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        guard let screen = window?.screen else { return }
        let target = FrameTarget()
        target.view = self
        let link = CADisplayLink(target: target, selector: #selector(FrameTarget.draw(_:)))
        let maxRate = Float(screen.maximumFramesPerSecond)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, maxRate), maximum: maxRate, preferred: maxRate)
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
        invalidateCanvas()
    }

    override func layoutSubviews() { super.layoutSubviews(); invalidateCanvas() }
    override func safeAreaInsetsDidChange() { super.safeAreaInsetsDidChange(); invalidateCanvas() }

    func setActive(_ active: Bool) {
        let wasActive = self.active
        self.active = active
        if active { invalidateCanvas() }
        else if wasActive {
            link?.isPaused = true
            if let state { queue.async { autoreleasepool { arcadia_ios_canvas_suspend(state.handle) } } }
        }
    }

    func invalidateCanvas() {
        dirty = true
        if active && !failed && !outstanding { link?.isPaused = false }
    }

    fileprivate func frame() {
        guard active, !outstanding, let screen = window?.screen else { return }
        guard let state else { failed = true; link?.isPaused = true; onError(); return }
        let scale = screen.scale
        let width = UInt32(clamping: Int((bounds.width * scale).rounded()))
        let height = UInt32(clamping: Int((bounds.height * scale).rounded()))
        guard width > 0, height > 0 else { link?.isPaused = true; return }
        let insets = safeAreaInsets
        dirty = false
        outstanding = true
        link?.isPaused = true
        queue.async { [weak self] in
            let status = autoreleasepool {
                arcadia_ios_canvas_frame(state.handle, width, height, Float(scale), Float(insets.left * scale),
                                         Float(insets.top * scale), Float(insets.right * scale), Float(insets.bottom * scale))
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.outstanding = false
                if status < 0 {
                    self.failed = true
                    self.onError()
                } else {
                    if status & 2 != 0 { self.elements = nil }
                    if (self.dirty || status & 1 != 0) && self.active { self.link?.isPaused = false }
                }
            }
        }
    }

    private func send(_ kind: Int32, _ touch: UITouch) {
        let location = touch.location(in: self)
        let scale = window?.screen.scale ?? contentScaleFactor
        input(kind, Float(location.x * scale), Float(location.y * scale))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard pointer == nil, let touch = touches.first else { return }
        pointer = touch
        send(0, touch)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let pointer, touches.contains(pointer) { send(1, pointer) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let pointer, touches.contains(pointer) { self.pointer = nil; send(2, pointer) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let pointer, touches.contains(pointer) { self.pointer = nil; send(3, pointer) }
    }

    override var accessibilityElements: [Any]? {
        get {
            if let elements { return elements }
            guard let bytes = arcadia_app_semantics(app) else { return nil }
            defer { arcadia_string_free(bytes) }
            guard let tree = try? JSONDecoder().decode(Semantics.self, from: Data(bytes: bytes, count: strlen(bytes))) else { return nil }
            semantics = tree
            let scale = window?.screen.scale ?? contentScaleFactor
            elements = tree.nodes.compactMap { node in
                guard node.bounds.count == 4 else { return nil }
                let element = CanvasElement(accessibilityContainer: self)
                let (left, top, right, bottom) = (node.bounds[0], node.bounds[1], node.bounds[2], node.bounds[3])
                element.accessibilityFrameInContainerSpace = CGRect(x: left / scale, y: top / scale,
                    width: (right - left) / scale, height: (bottom - top) / scale)
                element.accessibilityLabel = node.label
                if node.heading { element.accessibilityTraits.insert(.header) }
                if node.selected { element.accessibilityTraits.insert(.selected) }
                if !node.enabled { element.accessibilityTraits.insert(.notEnabled) }
                if let token = node.token {
                    element.accessibilityTraits.insert(.button)
                    if node.enabled { element.activate = { [weak self] in self?.activate(token); return self != nil } }
                } else {
                    element.accessibilityTraits.insert(.staticText)
                }
                return element
            }
            return elements
        }
        set { elements = newValue as? [CanvasElement] }
    }

    override func accessibilityPerformEscape() -> Bool { back() }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        _ = accessibilityElements
        if direction == .down && semantics?.scroll_forward == true { input(5, 0, 0); return true }
        if direction == .up && semantics?.scroll_back == true { input(6, 0, 0); return true }
        return false
    }

    deinit {
        link?.invalidate()
        if let state { queue.async { autoreleasepool { arcadia_ios_canvas_close(state.handle) } } }
    }
}
