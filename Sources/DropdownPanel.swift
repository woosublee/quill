import AppKit
import QuillDesignTokens
import SwiftUI

extension View {
    /// Content that drops down from this control like its menu would: lined up
    /// with its leading edge, with no popover arrow, and open until a click
    /// outside, Escape, or the control closes it.
    func dropdownPanel<Content: View>(
        isPresented: Binding<Bool>,
        label: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        background(DropdownPanelAnchor(isPresented: isPresented, label: label, content: content))
    }
}

/// An invisible view behind the control: the panel takes its place from it.
private struct DropdownPanelAnchor<Content: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let label: String
    let content: () -> Content

    func makeCoordinator() -> DropdownPanelController { DropdownPanelController() }

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ nsView: NSView, context: Context) {
        let controller = context.coordinator
        controller.onClose = { isPresented = false }
        controller.isWanted = isPresented
        guard isPresented else {
            controller.close()
            return
        }
        guard !controller.isOpen else { return }
        let root = AnyView(DropdownPanelSurface(content: content()) { [weak controller] size in
            controller?.contentSize = size
        })
        // The anchor has no window or place yet while SwiftUI updates it.
        DispatchQueue.main.async { controller.open(root, below: nsView, label: label) }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: DropdownPanelController) {
        coordinator.onClose = {}
        coordinator.isWanted = false
        coordinator.close()
    }
}

/// The panel's own surface. The window around it is clear.
private struct DropdownPanelSurface<Content: View>: View {
    let content: Content
    let onSize: (CGSize) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: QuillRadius.radius12, style: .continuous)
    }

    var body: some View {
        content
            .fixedSize()
            .background(QuillTransparency.background(.ultraThickMaterial, reduceTransparency: reduceTransparency))
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5) }
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { onSize(proxy.size) }
                        .onChange(of: proxy.size) { onSize($0) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

@MainActor
private final class DropdownPanelController {
    static let gap: CGFloat = 4

    var onClose: () -> Void = {}
    /// Opening waits a turn, and a quick second click may close it meanwhile.
    var isWanted = false
    /// The surface's size; the panel follows it with its top edge in place.
    var contentSize: CGSize = .zero {
        didSet { if contentSize != oldValue { place() } }
    }

    private var panel: DropdownPanelWindow?
    private weak var anchor: NSView?
    private var mouseMonitor: Any?
    private var observers: [NSObjectProtocol] = []

    var isOpen: Bool { panel != nil }

    func open(_ root: AnyView, below anchor: NSView, label: String) {
        guard isWanted, panel == nil, let window = anchor.window else { return }
        self.anchor = anchor
        let panel = DropdownPanelWindow(
            contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.appearance = window.appearance
        panel.onCancel = { [weak self] in self?.dismiss() }
        panel.setAccessibilityLabel(label)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        contentSize = host.fittingSize
        place()
        window.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        watch(parent: window)
    }

    func close() {
        mouseMonitor.map(NSEvent.removeMonitor)
        mouseMonitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        guard let panel else { return }
        self.panel = nil
        contentSize = .zero
        let parent = panel.parent
        let wasKey = panel.isKeyWindow
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        if wasKey { parent?.makeKey() }
    }

    private func dismiss() {
        guard isOpen else { return }
        close()
        onClose()
    }

    private func watch(parent: NSWindow) {
        mouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            MainActor.assumeIsolated {
                // The control itself toggles the panel with its own click.
                if let self, !self.isInPanel(event.window), !self.isMouseOverAnchor { self.dismiss() }
            }
            return event
        }
        let center = NotificationCenter.default
        // Another window or app came forward without a click in this one.
        observers.append(center.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let window = notification.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, !self.isInPanel(window), !self.isMouseOverAnchor else { return }
                self.dismiss()
            }
        })
        observers.append(center.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.dismiss() } })
        observers.append(center.addObserver(
            forName: NSWindow.didResizeNotification, object: parent, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.place() } })
    }

    /// The panel, or a window it opened, such as an issue's details popover.
    private func isInPanel(_ window: NSWindow?) -> Bool {
        var window = window
        while let current = window {
            if current === panel { return true }
            window = current.parent
        }
        return false
    }

    private var anchorFrame: NSRect? {
        guard let anchor, let window = anchor.window else { return nil }
        return window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
    }

    private var isMouseOverAnchor: Bool {
        anchorFrame?.contains(NSEvent.mouseLocation) == true
    }

    private func place() {
        guard let panel, let anchorFrame, contentSize.width > 0, contentSize.height > 0 else { return }
        panel.setFrame(
            Self.frame(
                size: contentSize, below: anchorFrame,
                in: (anchor?.window?.screen ?? NSScreen.main)?.visibleFrame
            ),
            display: true
        )
        panel.invalidateShadow()
    }

    /// Under the control at its leading edge, moved only as far as it takes to
    /// stay on the screen.
    nonisolated static func frame(size: CGSize, below anchor: NSRect, in screen: NSRect?) -> NSRect {
        var origin = NSPoint(x: anchor.minX, y: anchor.minY - gap - size.height)
        if let screen {
            origin.x = max(screen.minX, min(origin.x, screen.maxX - size.width))
            origin.y = max(screen.minY, origin.y)
        }
        return NSRect(origin: origin, size: size)
    }
}

private final class DropdownPanelWindow: NSPanel {
    var onCancel: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel() }
}
