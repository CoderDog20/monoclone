import SwiftUI
import AppKit

/// Tells the layout how far the window's own traffic-light buttons reach, so the sidebar toggle never
/// overlaps them in a window and sits at the edge in full screen (where the buttons are hidden).
struct TrafficLightWatcher: NSViewRepresentable {
    let onChange: (CGFloat) -> Void
    func makeNSView(context: Context) -> Probe { let probe = Probe(); probe.onChange = onChange; return probe }
    func updateNSView(_ probe: Probe, context: Context) { probe.onChange = onChange }

    final class Probe: NSView {
        var onChange: ((CGFloat) -> Void)?
        private var observers: [NSObjectProtocol] = []
        private var lastInset: CGFloat?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver); observers = []
            lastInset = nil
            guard let window else { return }
            report(window)
            let center = NotificationCenter.default
            func watch(_ name: Notification.Name, fullScreen: Bool?) {
                observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in
                    guard let self, let window else { return }
                    self.report(window, forceFullScreen: fullScreen)
                })
            }
            watch(NSWindow.willEnterFullScreenNotification, fullScreen: true)
            watch(NSWindow.didEnterFullScreenNotification, fullScreen: true)
            watch(NSWindow.willExitFullScreenNotification, fullScreen: false)
            watch(NSWindow.didExitFullScreenNotification, fullScreen: false)
            watch(NSWindow.didResizeNotification, fullScreen: nil)
        }
        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        func report(_ window: NSWindow, forceFullScreen: Bool? = nil) {
            let full = forceFullScreen ?? window.styleMask.contains(.fullScreen)
            var inset: CGFloat = 10
            if !full {
                inset = 80
                if let zoom = window.standardWindowButton(.zoomButton), let parent = zoom.superview {
                    inset = max(60, parent.convert(zoom.frame, to: nil).maxX + 12)
                }
            }
            guard inset != lastInset else { return }
            lastInset = inset
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                self.onChange?(inset)
            }
        }
    }
}

/// How much of the neutral dark base shows over the glass window. Sidebar uses it too.
enum Glass { static let tint = 0.55 }

extension EnvironmentValues {
    @Entry var workspaceLiveResize = false
}

/// Window translucency for macOS 26: the window is non-opaque and a neutral system-material
/// backdrop sits behind the content. Works in full screen as well.
struct WindowGlass: NSViewRepresentable {
    let onResize: (Bool) -> Void

    func makeNSView(context: Context) -> GlassView {
        let view = GlassView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        view.onResize = onResize
        return view
    }
    func updateNSView(_ view: GlassView, context: Context) { view.onResize = onResize }

    final class GlassView: NSVisualEffectView {
        var onResize: ((Bool) -> Void)?

        override func viewWillStartLiveResize() {
            super.viewWillStartLiveResize()
            onResize?(true)
        }

        override func viewDidEndLiveResize() {
            super.viewDidEndLiveResize()
            onResize?(false)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
        }
    }
}
