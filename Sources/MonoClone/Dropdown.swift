import SwiftUI
import AppKit

/// Arrowless dropdown menus, closer to the reference app's menus than SwiftUI popovers.
///
/// Each menu is a borderless child `NSPanel` hosting SwiftUI content with a rounded dark
/// surface, hairline border and window shadow. It is anchored to the control that opened it,
/// kept on screen, and closes on Esc, on a click outside it (or outside its own submenus), or
/// when the app deactivates. Clicking the control that opened it again toggles it closed.
/// Submenus are ordinary dropdowns opened from inside a dropdown, so they become child panels
/// of their parent menu and clicks inside them do not close the parent.
enum DropdownEdge { case below, centeredBelow, trailingBelow, above, trailing }

extension View {
    func dropdown<Menu: View>(isPresented: Binding<Bool>, edge: DropdownEdge = .below, @ViewBuilder content: @escaping () -> Menu) -> some View {
        modifier(DropdownModifier(isPresented: isPresented, edge: edge, menu: content))
    }
}

struct DropdownModifier<Menu: View>: ViewModifier {
    @EnvironmentObject var store: Store
    @Binding var isPresented: Bool
    let edge: DropdownEdge
    let menu: () -> Menu

    func body(content: Content) -> some View {
        content.background(
            DropdownAnchor(isPresented: $isPresented, edge: edge,
                           root: isPresented ? AnyView(DropdownSurface { menu() }.environmentObject(store)) : nil)
        )
    }
}

/// Rounded surface shared by every dropdown.
struct DropdownSurface<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .glassCard(GlassKit.innerRadius)
            .padding(1)
            .fixedSize()
            .preferredColorScheme(AppearanceStore.shared.colorScheme)
    }
}

struct DropdownAnchor: NSViewRepresentable {
    @Binding var isPresented: Bool
    let edge: DropdownEdge
    let root: AnyView?

    func makeCoordinator() -> DropdownController { DropdownController() }

    func makeNSView(context: Context) -> AnchorView { AnchorView() }

    func updateNSView(_ view: AnchorView, context: Context) {
        let controller = context.coordinator
        let binding = $isPresented
        controller.onDismiss = { binding.wrappedValue = false }
        controller.edge = edge
        if isPresented, let root {
            if controller.isOpen { controller.update(root) }
            else {
                // The anchor may not be in a window during the first layout pass.
                Task { @MainActor in if controller.wantsOpen { controller.show(from: view, root: root) } }
            }
            controller.wantsOpen = true
        } else {
            controller.wantsOpen = false
            controller.close()
        }
    }

    static func dismantleNSView(_ view: AnchorView, coordinator: DropdownController) {
        coordinator.wantsOpen = false
        coordinator.close()
    }

    final class AnchorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

final class DropdownPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor final class DropdownController {
    /// Timestamp of the Esc key event that already closed a menu, so a parent menu that
    /// becomes key in the same event does not close too.
    private static var handledEscape: TimeInterval = -1
    var onDismiss: (() -> Void)?
    var edge: DropdownEdge = .below
    var wantsOpen = false
    private(set) var panel: DropdownPanel?
    private var hosting: NSHostingView<AnyView>?
    private weak var anchor: NSView?
    private var monitor: Any?
    private var resignObserver: NSObjectProtocol?

    var isOpen: Bool { panel != nil }

    func show(from anchor: NSView, root: AnyView) {
        guard panel == nil, let parent = anchor.window else { return }
        self.anchor = anchor
        let hosting = NSHostingView(rootView: AnyView(root.scrollIndicators(.never)))
        let panel = DropdownPanel(contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.appearance = NSAppearance(named: AppearanceStore.shared.isDark ? .darkAqua : .aqua)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.animationBehavior = .utilityWindow
        panel.contentView = hosting
        self.panel = panel
        self.hosting = hosting
        position()
        parent.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            if event.type == .keyDown {
                // Esc closes only the frontmost (key) menu.
                guard event.keyCode == 53 else { return event }
                if event.timestamp == DropdownController.handledEscape { return nil }
                if panel.isKeyWindow { DropdownController.handledEscape = event.timestamp; self.dismiss(); return nil }
                return event
            }
            if self.owns(event.window) { return event }
            if let anchor = self.anchor, let window = anchor.window, event.window === window,
               anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) {
                return event // the opening control toggles the menu itself
            }
            self.dismiss()
            return event
        }
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }

    func update(_ root: AnyView) {
        guard let hosting else { return }
        hosting.rootView = AnyView(root.scrollIndicators(.never))
        position()
        panel?.invalidateShadow()
    }

    /// True for this panel and any submenu panels opened from it.
    private func owns(_ window: NSWindow?) -> Bool {
        guard let panel, var current = window else { return false }
        while true {
            if current === panel { return true }
            guard let parent = current.parent else { return false }
            current = parent
        }
    }

    private func position() {
        guard let panel, let hosting, let anchor, let window = anchor.window else { return }
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        var origin: NSPoint
        switch edge {
        case .centeredBelow: origin = NSPoint(x: rect.midX - size.width / 2, y: rect.minY - size.height - 4)
        case .trailingBelow: origin = NSPoint(x: rect.maxX - size.width, y: rect.minY - size.height - 4)
        case .below: origin = NSPoint(x: rect.minX, y: rect.minY - size.height - 4)
        case .above: origin = NSPoint(x: rect.minX, y: rect.maxY + 4)
        case .trailing: origin = NSPoint(x: rect.maxX + 6, y: rect.maxY - size.height + 5)
        }
        if let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            if edge == .trailing && origin.x + size.width > screen.maxX { origin.x = rect.minX - size.width - 6 }
            if (edge == .below || edge == .centeredBelow || edge == .trailingBelow),
               origin.y < screen.minY, rect.maxY + 4 + size.height <= screen.maxY {
                origin.y = rect.maxY + 4
            }
            if edge == .above && origin.y + size.height > screen.maxY { origin.y = rect.minY - size.height - 4 }
            origin.x = min(max(origin.x, screen.minX + 4), screen.maxX - size.width - 4)
            origin.y = min(max(origin.y, screen.minY + 4), screen.maxY - size.height - 4)
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func dismiss() {
        close()
        onDismiss?()
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        guard let panel else { return }
        let parent = panel.parent
        self.panel = nil
        hosting = nil
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        // Return focus to the window that opened the menu (the workspace or a parent menu).
        if let parent, parent.isVisible { parent.makeKey() }
    }
}
