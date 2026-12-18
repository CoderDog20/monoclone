import SwiftUI
import AppKit

/// The draggable wall between the sidebar and the chat, as a real AppKit view.
///
/// The earlier SwiftUI drag gesture did not take hold in the real window. This one gets the mouse
/// events itself (so a press on it never moves the window), shows the resize cursor through cursor
/// rects, and reports where the pointer is from the window's left side.
struct SidebarResizeHandle: NSViewRepresentable {
    /// The sidebar's current width (0 while it is hidden).
    var edge: () -> CGFloat
    /// Pointer distance from the window's left side while dragging; the owner clamps it or hides the sidebar.
    var onDrag: (CGFloat) -> Void
    var onDoubleClick: () -> Void
    var fromRight = false

    func makeNSView(context: Context) -> Handle { let view = Handle(); apply(view); return view }
    func updateNSView(_ view: Handle, context: Context) { apply(view) }
    private func apply(_ view: Handle) { view.edge = edge; view.onDrag = onDrag; view.onDoubleClick = onDoubleClick; view.fromRight = fromRight }

    final class Handle: NSView {
        var edge: () -> CGFloat = { 0 }
        var onDrag: (CGFloat) -> Void = { _ in }
        var onDoubleClick: () -> Void = {}
        var fromRight = false
        private var startX: CGFloat = 0, startEdge: CGFloat = 0

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); window?.invalidateCursorRects(for: self) }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); window?.invalidateCursorRects(for: self) }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { onDoubleClick(); return }
            startX = event.locationInWindow.x; startEdge = edge()
        }
        /// Moves by how far the pointer travelled, so grabbing the wall a few points off does not make it jump.
        override func mouseDragged(with event: NSEvent) { onDrag(startEdge + (event.locationInWindow.x - startX) * (fromRight ? -1 : 1)) }
    }
}

/// Bringing the pointer to the left edge of the screen pulls a hidden sidebar back out.
enum EdgeReveal {
    /// True only when the pointer has just arrived at the edge: it was away from it a moment ago, no button is held,
    /// and the sidebar is hidden. Dragging the sidebar shut against the edge therefore does not open it again.
    static func shouldReveal(previousX: CGFloat?, x: CGFloat, screenMinX: CGFloat, sidebarHidden: Bool, buttonDown: Bool) -> Bool {
        guard sidebarHidden, !buttonDown else { return false }
        return x <= screenMinX + 1.5 && (previousX ?? .infinity) > screenMinX + 4
    }
}

/// Watches the pointer for `EdgeReveal`. It takes no part in hit testing.
struct EdgeRevealWatcher: NSViewRepresentable {
    var sidebarHidden: Bool
    var onReveal: () -> Void

    func makeNSView(context: Context) -> Probe { let probe = Probe(); probe.sidebarHidden = sidebarHidden; probe.onReveal = onReveal; return probe }
    func updateNSView(_ probe: Probe, context: Context) { probe.sidebarHidden = sidebarHidden; probe.onReveal = onReveal }

    final class Probe: NSView {
        var sidebarHidden = false
        var onReveal: () -> Void = {}
        private var monitors: [Any] = []
        private var previousX: CGFloat?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            monitors.forEach(NSEvent.removeMonitor); monitors = []
            guard window != nil else { return }
            let kinds: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
            // Local: pointer over this app. Global: the pointer is over another app's window.
            if let local = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] event in self?.moved(); return event }) { monitors.append(local) }
            if let global = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] _ in self?.moved() }) { monitors.append(global) }
        }
        deinit { monitors.forEach(NSEvent.removeMonitor) }

        private func moved() {
            let point = NSEvent.mouseLocation
            defer { previousX = point.x }
            guard let window, window.isVisible, let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }), window.screen == screen else { return }
            if EdgeReveal.shouldReveal(previousX: previousX, x: point.x, screenMinX: screen.frame.minX, sidebarHidden: sidebarHidden, buttonDown: NSEvent.pressedMouseButtons != 0) {
                DispatchQueue.main.async { [weak self] in self?.onReveal() }
            }
        }
    }
}
